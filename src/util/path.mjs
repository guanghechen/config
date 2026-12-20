import fs from 'node:fs'
import path from 'node:path'

/**
 * Whether `child` is `parent` itself or lies inside it, comparing the paths as given.
 *
 * @param {string} parent
 * @param {string} child
 * @return {boolean}
 */
export function is_within(parent, child) {
  const relative = path.relative(parent, child)
  return relative === '' || (relative !== '..' && !relative.startsWith(`..${path.sep}`) && !path.isAbsolute(relative))
}

/**
 * @param {string|null|undefined} filepath
 * @return {boolean}
 */
export function is_directory(filepath) {
  return !!filepath && fs.existsSync(filepath) && fs.statSync(filepath).isDirectory()
}

/**
 * @param {string|null|undefined} filepath
 * @return {boolean}
 */
export function is_file(filepath) {
  return !!filepath && fs.existsSync(filepath) && fs.statSync(filepath).isFile()
}

/**
 * @param {string} filepath
 * @param {import('#stl/reporter').IReporter} reporter
 */
export async function touch(filepath, reporter) {
  if (fs.existsSync(filepath)) {
    try {
      const now = new Date()
      fs.utimesSync(filepath, now, now)
    } catch (error) {
      reporter.error('Error touching file:', { filepath, error })
    }
  }
}
