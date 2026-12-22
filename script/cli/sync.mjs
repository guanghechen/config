#!/usr/bin/env node

import { randomUUID } from "node:crypto";
import { chmod, readFile, rename, rm, stat, writeFile } from "node:fs/promises";
import path from "node:path";

// The local suffix starts at the contiguous hooks.state block immediately
// before the divider, or at the divider if Codex hasn't written state yet.
export const DIVIDER = "#".repeat(100);
const DEFAULT_CONFIG_MODE = 0o600;
const SPECIAL_SYMBOL_RE = /^\$\{([A-Z][A-Z0-9_]*)\}/u;

// Keep environment access explicit: shared config templates must not become
// arbitrary environment-variable interpolation, which could expose secrets.
const SPECIAL_SYMBOLS = new Map([
  ["HOME", ({ platform }) => platform === "win32" ? "USERPROFILE" : "HOME"],
  ["CODEX_HOME", () => "CODEX_HOME"],
]);

const defaultCodexHome = path.resolve(import.meta.dirname, "../..");

async function main() {
  const localConfigPath = await syncConfig();
  console.log(`updated ${localConfigPath}`);
}

export async function syncConfig({
  codexHome = defaultCodexHome,
  renderedSharedConfig,
} = {}) {
  const resolvedCodexHome = path.resolve(codexHome);
  const sharedConfigPath = path.join(resolvedCodexHome, "config.shared.toml");
  const localConfigPath = path.join(resolvedCodexHome, "config.toml");
  const [sharedConfig, existingConfig] = await Promise.all([
    renderedSharedConfig === undefined
      ? readFile(sharedConfigPath, "utf8").then((source) => renderSharedConfig(source))
      : renderedSharedConfig,
    readOptionalFile(localConfigPath),
  ]);
  configBoundary(sharedConfig, { shared: true });
  const preservedSuffix = existingConfig === null
    ? `${DIVIDER}\n\n`
    : localConfigSuffix(existingConfig, localConfigPath);
  const nextConfig = `${trimTrailingNewlines(sharedConfig)}\n\n${preservedSuffix}`;

  await writeAtomic(localConfigPath, nextConfig);
  return localConfigPath;
}

export function renderSharedConfig(
  source,
  { environment = process.env, platform = process.platform } = {},
) {
  // Scan the source instead of parse/serialize so comments, ordering, and
  // formatting remain untouched while replacements stay TOML-string aware.
  let unchangedStart = 0;
  let rendered = "";

  function onSymbol(index, quote) {
    const symbolMatch = source.slice(index).match(SPECIAL_SYMBOL_RE);
    const environmentKeyFor = SPECIAL_SYMBOLS.get(symbolMatch?.[1]);
    if (!environmentKeyFor) {
      return;
    }
    if (quote === null) {
      throw new Error(`${symbolMatch[0]} must appear inside a TOML string`);
    }

    const environmentKey = environmentKeyFor({ platform });
    const value = environment[environmentKey];
    if (typeof value !== "string" || value.length === 0) {
      throw new Error(`cannot expand ${symbolMatch[0]}: ${environmentKey} is not set`);
    }

    rendered += source.slice(unchangedStart, index);
    rendered += renderSymbolValue(value, quote, symbolMatch[0], environmentKey);
    unchangedStart = index + symbolMatch[0].length;
  }

  scanToml(source, { onSymbol });
  return rendered + source.slice(unchangedStart);
}

// A line inside a multiline string or array cannot start a table or divider.
function scanToml(source, { onLine, onSymbol }) {
  let quote = null;
  let inComment = false;
  let depth = 0;
  for (let index = 0; index < source.length; index += 1) {
    const char = source[index];

    if (inComment) {
      if (char === "\n") {
        inComment = false;
      }
      continue;
    }

    if (quote === null) {
      if (onLine && depth === 0 && (index === 0 || source[index - 1] === "\n")) {
        const end = source.indexOf("\n", index);
        const line = source.slice(index, end < 0 ? source.length : end).replace(/\r$/u, "");
        if (onLine(line, index) === false) return;
      }
      if (char === "[" || char === "{") depth += 1;
      if (char === "]" || char === "}") depth -= 1;
      if (char === "#") {
        inComment = true;
        continue;
      }
      const openingQuote = quoteAt(source, index);
      if (openingQuote) {
        quote = openingQuote;
        index += openingQuote.length - 1;
        continue;
      }
    } else {
      if (quote.startsWith('"') && char === "\\") {
        index += 1;
        continue;
      }
      const closingQuoteLength = quoteRunLength(source, index, quote);
      if (closingQuoteLength > 0) {
        index += closingQuoteLength - 1;
        quote = null;
        continue;
      }
    }

    if (char === "$") onSymbol?.(index, quote);
  }
}

function quoteAt(source, index) {
  for (const quote of ['"""', "'''", '"', "'"]) {
    if (source.startsWith(quote, index)) {
      return quote;
    }
  }
  return null;
}

function quoteRunLength(source, index, quote) {
  if (quote.length === 1) {
    return source.startsWith(quote, index) ? 1 : 0;
  }
  if (source[index] !== quote[0]) {
    return 0;
  }

  let length = 1;
  while (source[index + length] === quote[0]) {
    length += 1;
  }
  return length >= quote.length ? length : 0;
}

function renderSymbolValue(value, quote, symbol, environmentKey) {
  if (quote.startsWith('"')) {
    return JSON.stringify(value).slice(1, -1);
  }

  const invalidLiteralValue = quote === "'"
    ? value.includes("'") || /[\r\n]/u.test(value)
    : value.includes("'''");
  if (invalidLiteralValue) {
    throw new Error(
      `cannot expand ${symbol} from ${environmentKey} safely inside a TOML literal string`,
    );
  }
  return value;
}

async function readOptionalFile(filePath) {
  try {
    return await readFile(filePath, "utf8");
  } catch (error) {
    if (error?.code === "ENOENT") {
      return null;
    }
    throw error;
  }
}

// Only inspect the root and hooks keys. Leave arbitrary quoted hook IDs intact.
function leadingKey(text) {
  const key = text.match(/^(?:[\w-]+|'[^']*'|"[^"\\]*")/u)?.[0];
  if (!key) throw new Error("unsupported escaped key in config layout");
  return [key.replace(/^['"]|['"]$/gu, ""), text.slice(key.length).trimStart()];
}

function configBoundary(source, { shared = false } = {}) {
  let scope = "root";
  let stateStart;
  let dividerStart;

  function onLine(line, index) {
    if (line === DIVIDER) {
      if (shared) throw new Error("config.shared.toml must not contain a local divider");
      dividerStart = index;
      return false;
    }
    const text = line.trimStart();
    if (!text || text.startsWith("#")) return;
    const header = text.startsWith("[");
    if (!header && scope === "other") return;

    const [key, rest] = leadingKey(text.replace(/^\[\[?[ \t]*/u, ""));
    if (!header) {
      if ((scope === "root" && key === "hooks") || (scope === "hooks" && key === "state")) {
        throw new Error("use explicit hook tables and keep hooks.state local");
      }
      return;
    }

    scope = key === "hooks" && rest.startsWith("]") ? "hooks" : "other";
    const hookChild = key === "hooks" && rest.startsWith(".");
    if (hookChild && leadingKey(rest.slice(1).trimStart())[0] === "state") {
      if (shared) throw new Error("config.shared.toml must not contain hooks.state");
      stateStart ??= index;
    } else if (stateStart !== undefined) {
      throw new Error("hooks.state tables must be contiguous immediately before the divider");
    }
  }

  scanToml(source, { onLine });
  return { stateStart, dividerStart };
}

function localConfigSuffix(existingConfig, localConfigPath) {
  const { stateStart, dividerStart } = configBoundary(existingConfig);
  if (dividerStart === undefined) {
    // Guessing this ownership boundary could overwrite local-only configuration.
    throw new Error(
      `${localConfigPath} does not contain a line of exactly 100 '#' characters`,
    );
  }

  const suffix = existingConfig.slice(dividerStart);
  if (
    !suffix.startsWith(`${DIVIDER}\n\n`)
    && !suffix.startsWith(`${DIVIDER}\r\n\r\n`)
  ) {
    throw new Error(`the first divider in ${localConfigPath} must be followed by a blank line`);
  }
  // With no preserved state table, bare keys would inherit the new shared scope.
  if (stateStart !== undefined) return existingConfig.slice(stateStart);
  const first = suffix.split(/\r?\n/u).find((line) => !/^\s*(?:#|$)/u.test(line));
  if (first && !first.trimStart().startsWith("[")) {
    throw new Error("local settings below the divider must start with a table header");
  }
  return suffix;
}

function trimTrailingNewlines(value) {
  return value.replace(/(?:\r?\n)+$/u, "");
}

export async function writeAtomic(filePath, contents) {
  // A sibling temporary file keeps rename on the same filesystem and atomic.
  const tmpPath = `${filePath}.${process.pid}.${randomUUID()}.tmp`;
  const mode = await targetMode(filePath);

  try {
    await writeFile(tmpPath, contents, { mode });
    // File creation applies umask; restore the target's exact mode before replacement.
    await chmod(tmpPath, mode);
    await rename(tmpPath, filePath);
  } catch (error) {
    try {
      await rm(tmpPath, { force: true });
    } catch (cleanupError) {
      throw new AggregateError(
        [error, cleanupError],
        `failed to update ${filePath} and remove temporary file ${tmpPath}`,
      );
    }
    throw error;
  }
}

async function targetMode(filePath) {
  try {
    return (await stat(filePath)).mode & 0o7777;
  } catch (error) {
    if (error?.code === "ENOENT") {
      return DEFAULT_CONFIG_MODE;
    }
    throw error;
  }
}

if (import.meta.main) {
  main().catch((error) => {
    console.error(error instanceof Error ? error.message : String(error));
    process.exitCode = 1;
  });
}
