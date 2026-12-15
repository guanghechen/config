import { isProtectedFromWrite, isSensitiveFile } from "./sensitive.ts"

/**
 * Bash guardrail mirroring Claude Code's Read and Edit deny rules: find a command that reads
 * a sensitive file (content-exposing programs and input redirections) or writes a protected
 * one (output redirections, `tee`, `sed -i`).
 *
 * Pattern matching cannot follow shell variables, command substitution, xargs piping, or
 * self-written scripts (`node -e ...`). It blocks the obvious paths only; defense in depth
 * is the goal, not a sandbox.
 */

export interface ISensitiveCommandHit {
  readonly command: string
  readonly target: string
  readonly access: "read" | "write"
}

interface IShellRedirect {
  readonly operator: string
  readonly target: string
}

interface IShellCommand {
  readonly words: readonly string[]
  readonly redirects: readonly IShellRedirect[]
}

const DANGEROUS_COMMANDS: ReadonlySet<string> = new Set([
  // read content
  "cat", "bat", "less", "more", "head", "tail", "tac", "nl", "od", "xxd", "hexdump", "strings",
  // search / transform (output content)
  "rg", "grep", "egrep", "fgrep", "ag", "ack", "sed", "awk", "cut", "tr",
  // load / execute (exfiltrates env into shell)
  "source", ".",
  // network outbound
  "curl", "wget", "nc", "ncat", "socat", "scp", "rsync", "sftp", "ftp",
  // archive (can wrap a sensitive file for transport)
  "tar", "zip", "gzip", "bzip2", "xz", "7z", "gpg", "openssl",
  // editors (rare under non-interactive bash but cheap to cover)
  "vim", "nvim", "vi", "nano", "emacs", "view",
])

const PROCESS_WRAPPERS: ReadonlySet<string> = new Set([
  "timeout", "time", "nice", "nohup", "stdbuf", "xargs", "sudo", "env", "exec", "command", "builtin",
])

const SHELL_DASH_C: ReadonlySet<string> = new Set(["bash", "sh", "zsh", "fish", "dash", "ash", "ksh"])

// Commands that join their arguments into a script and run it.
const SCRIPT_RUNNERS: ReadonlySet<string> = new Set(["eval", "watch"])

const SEARCH_COMMANDS: ReadonlySet<string> = new Set(["rg", "grep", "egrep", "fgrep"])
const SEARCH_VALUE_OPTIONS: ReadonlySet<string> = new Set([
  "-A", "--after-context", "-B", "--before-context", "-C", "--context",
  "-m", "--max-count", "--max-depth", "--max-filesize", "-M", "--max-columns",
  "-g", "--glob", "--iglob", "-t", "--type", "-T", "--type-not", "--type-add", "--type-clear",
  "-E", "--encoding", "--engine", "--dfa-size-limit", "--regex-size-limit", "-j", "--threads",
  "--replace", "--sort", "--sortr", "--color", "--colors", "--path-separator",
  "--field-context-separator", "--field-match-separator", "--context-separator",
  "--hostname-bin", "--hyperlink-format", "--pre", "--pre-glob",
  "--include", "--exclude", "--exclude-dir", "--label", "--binary-files",
  "-d", "--directories", "-D", "--devices",
])

// Longest first, so `>>` is not read as `>`.
const REDIRECT_OPERATORS: readonly string[] = ["&>>", "&>", "<<<", "<<-", "<<", ">>", "<&", ">&", "<>", ">|", "<", ">"]
const HEREDOC_OPERATORS: ReadonlySet<string> = new Set(["<<", "<<-"])
// `<>` opens its target for both reading and writing.
const READ_REDIRECTS: ReadonlySet<string> = new Set(["<", "<>"])
const WRITE_REDIRECTS: ReadonlySet<string> = new Set([">", ">>", ">|", "&>", "&>>", ">&", "<>"])

/** First command in `script` that reads a sensitive file or writes a protected one. */
export function findSensitiveCommand(script: string): ISensitiveCommandHit | undefined {
  for (const command of parseScript(script)) {
    const hit = inspectRedirects(command.redirects) ?? inspectWords(command.words)
    if (hit) return hit
  }
  return undefined
}

function inspectRedirects(redirects: readonly IShellRedirect[]): ISensitiveCommandHit | undefined {
  for (const { operator, target } of redirects) {
    // `>&2` and `2>&1` duplicate a descriptor rather than open a file.
    if (/^(?:\d+|-)$/.test(target)) continue
    if (WRITE_REDIRECTS.has(operator) && isProtectedFromWrite(target)) {
      return { command: "redirection", target, access: "write" }
    }
    if (READ_REDIRECTS.has(operator) && isSensitiveFile(target)) {
      return { command: "redirection", target, access: "read" }
    }
  }
  return undefined
}

function inspectWords(words: readonly string[]): ISensitiveCommandHit | undefined {
  let i = 0
  // Skip leading `FOO=bar` assignments and process wrappers like `timeout 5`.
  while (i < words.length) {
    if (isEnvAssignment(words[i])) {
      i++
      continue
    }
    if (PROCESS_WRAPPERS.has(words[i])) {
      i++
      while (i < words.length && isWrapperArg(words[i])) i++
      continue
    }
    break
  }
  const command = words[i]
  if (!command) return undefined

  const base = command.slice(command.lastIndexOf("/") + 1)
  const args = words.slice(i + 1)

  // `bash -lc "real command"`: recurse into the script the shell runs.
  if (SHELL_DASH_C.has(base)) {
    const script = shellScript(args)
    return script === undefined ? undefined : findSensitiveCommand(script)
  }

  if (SCRIPT_RUNNERS.has(base)) {
    let j = 0
    while (j < args.length && isWrapperArg(args[j])) j++ // watch -n 2
    return findSensitiveCommand(args.slice(j).join(" "))
  }

  const sed = base === "sed" ? sedArguments(args) : undefined
  const written = base === "tee" ? teeFiles(args) : sed?.inPlace ? sed.files : []
  const overwritten = written.find(isProtectedFromWrite)
  if (overwritten !== undefined) return { command: base, target: overwritten, access: "write" }

  if (!DANGEROUS_COMMANDS.has(base)) return undefined

  const files = SEARCH_COMMANDS.has(base)
    ? searchFileArguments(base, args)
    : sed
      ? [...sed.scriptFiles, ...sed.files]
      : args
  const target = files.find(looksSensitive)
  return target === undefined ? undefined : { command: base, target, access: "read" }
}

function looksSensitive(word: string): boolean {
  const cleaned = word.replace(/^@/, "") // curl --data @file
  if (!cleaned || cleaned.startsWith("-")) return false
  return isSensitiveFile(cleaned)
}

function teeFiles(args: readonly string[]): string[] {
  const end = args.indexOf("--")
  const options = end === -1 ? args : args.slice(0, end)
  const files = options.filter((arg) => arg === "-" || !arg.startsWith("-"))
  return end === -1 ? files : files.concat(args.slice(end + 1))
}

interface ISedArguments {
  /** Input files, rewritten in place when `inPlace` is set. */
  readonly files: readonly string[]
  /** Script files given with -f / --file. */
  readonly scriptFiles: readonly string[]
  readonly inPlace: boolean
}

/** Split `sed` arguments into files and script files; an inline script is neither. */
function sedArguments(args: readonly string[]): ISedArguments {
  let inPlace = false
  let explicitScript = false
  const scriptFiles: string[] = []
  const positional: string[] = []

  for (let i = 0; i < args.length; i++) {
    const arg = args[i]
    if (arg === "--") {
      positional.push(...args.slice(i + 1))
      break
    }
    if (arg.startsWith("--")) {
      const equals = arg.indexOf("=")
      const option = equals === -1 ? arg : arg.slice(0, equals)
      if (option === "--in-place") inPlace = true
      else if (option === "--expression" || option === "--file") {
        explicitScript = true
        const value = equals === -1 ? args[++i] : arg.slice(equals + 1)
        if (option === "--file" && value) scriptFiles.push(value)
      } else if (option === "--line-length" && equals === -1) i++
      continue
    }
    if (arg.startsWith("-") && arg !== "-") {
      for (let j = 1; j < arg.length; j++) {
        const option = arg[j]
        // -i takes the rest of the cluster as its backup suffix.
        if (option === "i") {
          inPlace = true
          break
        }
        if (option === "e" || option === "f" || option === "l") {
          const value = arg.slice(j + 1) || args[++i]
          if (option !== "l") explicitScript = true
          if (option === "f" && value) scriptFiles.push(value)
          break
        }
      }
      continue
    }
    positional.push(arg)
  }

  return { files: explicitScript ? positional : positional.slice(1), scriptFiles, inPlace }
}

function searchFileArguments(command: string, args: readonly string[]): string[] {
  const files: string[] = []
  const positional: string[] = []
  let explicitPattern = false
  let options = true

  for (let i = 0; i < args.length; i++) {
    const arg = args[i]
    if (options && arg === "--") {
      options = false
      continue
    }
    if (options && arg.startsWith("--")) {
      const equals = arg.indexOf("=")
      const option = equals === -1 ? arg : arg.slice(0, equals)
      if (option === "--files") explicitPattern = true
      if (option === "--regexp" || option === "--file" || option === "--exclude-from") {
        const value = equals === -1 ? args[++i] : arg.slice(equals + 1)
        if (option !== "--exclude-from") explicitPattern = true
        if (option !== "--regexp" && value) files.push(value)
      } else if (SEARCH_VALUE_OPTIONS.has(option) && equals === -1) {
        i++
      }
      continue
    }
    if (options && arg.startsWith("-") && arg !== "-") {
      for (let j = 1; j < arg.length; j++) {
        const option = "-" + arg[j]
        if (option === "-e" || option === "-f") {
          const value = arg.slice(j + 1) || args[++i]
          explicitPattern = true
          if (option === "-f" && value) files.push(value)
          break
        }
        // grep -E/-r are flags; rg -E/-r consume an encoding/replacement.
        const takesValue = SEARCH_VALUE_OPTIONS.has(option) && (option !== "-E" || command === "rg")
        if (takesValue || (option === "-r" && command === "rg")) {
          if (j === arg.length - 1) i++
          break
        }
      }
      continue
    }
    positional.push(arg)
  }

  // An explicit pattern can follow file operands, so decide after parsing all options.
  return files.concat(explicitPattern ? positional : positional.slice(1))
}

/**
 * Split a script into simple commands the way the shell reads them. Quotes and backslashes
 * keep `|`, `;`, `&`, `<`, `>` and whitespace inside a word, so quoted patterns and programs
 * such as `rg "a|b"` or `awk '{x; y}'` stay whole. Redirections are set apart from words,
 * and heredoc bodies and comments are skipped, since they are text rather than commands.
 */
function parseScript(script: string): IShellCommand[] {
  const commands: IShellCommand[] = []
  let words: string[] = []
  let redirects: IShellRedirect[] = []
  let word: string | null = null
  let pending: string | null = null
  // Heredocs opened on the current line; their bodies start after its newline.
  const heredocs: Array<{ readonly delimiter: string; readonly stripTabs: boolean }> = []

  const endWord = (): void => {
    if (word === null) return
    if (pending === null) words.push(word)
    else if (HEREDOC_OPERATORS.has(pending)) heredocs.push({ delimiter: word, stripTabs: pending === "<<-" })
    // A here-string feeds its word to stdin; it names no file.
    else if (pending !== "<<<") redirects.push({ operator: pending, target: word })
    pending = null
    word = null
  }
  const endCommand = (): void => {
    endWord()
    pending = null
    if (words.length > 0 || redirects.length > 0) commands.push({ words, redirects })
    words = []
    redirects = []
  }

  for (let i = 0; i < script.length; i++) {
    const ch = script[i]
    if (ch === "'") {
      const end = script.indexOf("'", i + 1)
      const stop = end === -1 ? script.length : end
      word = (word ?? "") + script.slice(i + 1, stop)
      i = stop
    } else if (ch === '"') {
      word ??= ""
      for (i++; i < script.length && script[i] !== '"'; i++) {
        if (script[i] === "\\" && '$`"\\\n'.includes(script[i + 1] ?? "")) i++
        word += script[i]
      }
    } else if (ch === "\\") {
      i++
      if (i < script.length && script[i] !== "\n") word = (word ?? "") + script[i]
    } else if (ch === "#" && word === null) {
      const end = script.indexOf("\n", i)
      i = (end === -1 ? script.length : end) - 1
    } else if ((ch === "<" || ch === ">") && script[i + 1] === "(") {
      // Process substitution stays a literal word, as before redirections were recognized.
      word = (word ?? "") + ch
    } else if (ch === "<" || ch === ">" || (ch === "&" && script[i + 1] === ">")) {
      const operator = REDIRECT_OPERATORS.find((candidate) => script.startsWith(candidate, i)) ?? ch
      // A number glued to the operator names a descriptor, as in `2>file`.
      if (word !== null && /^\d+$/.test(word)) word = null
      endWord()
      pending = operator
      i += operator.length - 1
    } else if (ch === "\n") {
      endCommand()
      i = skipHeredocBodies(script, i + 1, heredocs) - 1
      heredocs.length = 0
    } else if (ch === ";" || ch === "&" || ch === "|") {
      endCommand()
    } else if (/\s/.test(ch)) {
      endWord()
    } else {
      word = (word ?? "") + ch
    }
  }
  endCommand()
  return commands
}

/** Index just past the bodies of `heredocs`, which start at `start`, in order. */
function skipHeredocBodies(
  script: string,
  start: number,
  heredocs: ReadonlyArray<{ readonly delimiter: string; readonly stripTabs: boolean }>,
): number {
  let position = start
  for (const { delimiter, stripTabs } of heredocs) {
    while (position < script.length) {
      const end = script.indexOf("\n", position)
      const lineEnd = end === -1 ? script.length : end
      const line = script.slice(position, lineEnd)
      position = end === -1 ? script.length : end + 1
      if ((stripTabs ? line.replace(/^\t+/, "") : line) === delimiter) break
    }
  }
  return position
}

/**
 * The script a shell runs with -c, or undefined when it runs a file or stays interactive.
 * The c may sit in a cluster such as -lc or -ec, and options may follow it, as in
 * `bash -c -l "..."`, so the script is the first operand after all options.
 */
function shellScript(args: readonly string[]): string | undefined {
  let command = false
  for (let i = 0; i < args.length; i++) {
    const arg = args[i]
    if (arg === "--") return command ? args[i + 1] : undefined
    if (arg.startsWith("--")) continue
    if (/^[-+][A-Za-z]+$/.test(arg)) {
      if (arg[0] === "-" && arg.includes("c")) command = true
      if (/[oO]/.test(arg)) i++ // -o / -O take an option name
      continue
    }
    return command ? arg : undefined
  }
  return undefined
}

function isEnvAssignment(word: string): boolean {
  return /^[A-Za-z_][A-Za-z0-9_]*=/.test(word)
}

function isWrapperArg(word: string): boolean {
  if (word.startsWith("-")) return true // -n, --null-stdin
  if (/^\d+(?:[smhd]|ms)?$/.test(word)) return true // 5, 30s, 1m
  return isEnvAssignment(word) // env FOO=bar
}
