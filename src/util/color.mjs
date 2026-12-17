/**
 * Convert hex color to closest ANSI 256 color code
 * @param {string} hex - Hex color string (e.g., "#89B4FA" or "89B4FA")
 * @return {number} ANSI 256 color code (0-255)
 * @throws {TypeError} when `hex` is not #RRGGBB or RRGGBB
 */
export function hex2ansi256(hex) {
  const match = /^#?([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(hex)
  if (!match) throw new TypeError(`Expected #RRGGBB or RRGGBB, got ${JSON.stringify(hex)}`)
  const r = Number.parseInt(match[1], 16)
  const g = Number.parseInt(match[2], 16)
  const b = Number.parseInt(match[3], 16)

  // Check grayscale (232-255)
  if (r === g && g === b) {
    if (r < 8) return 16
    if (r > 248) return 231
    // The ramp ends at 238 (index 255); 243-248 would otherwise round to 256.
    return Math.min(23, Math.round((r - 8) / 10)) + 232
  }

  // Convert to 6x6x6 color cube (16-231)
  const ri = r < 48 ? 0 : r < 115 ? 1 : Math.min(5, Math.floor((r - 35) / 40))
  const gi = g < 48 ? 0 : g < 115 ? 1 : Math.min(5, Math.floor((g - 35) / 40))
  const bi = b < 48 ? 0 : b < 115 ? 1 : Math.min(5, Math.floor((b - 35) / 40))
  return 16 + 36 * ri + 6 * gi + bi
}

/**
 * Composite a #RRGGBB or #RRGGBBAA foreground over an opaque #RRGGBB background.
 * @param {string} foreground
 * @param {string} background
 * @return {string} an opaque #RRGGBB color
 */
export function compositeHex(foreground, background) {
  const foregroundMatch = /^#([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})(?:([0-9a-f]{2}))?$/i.exec(foreground)
  const backgroundMatch = /^#([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(background)
  if (!foregroundMatch || !backgroundMatch) {
    throw new TypeError('Expected #RRGGBB or #RRGGBBAA foreground and #RRGGBB background')
  }

  const alpha = foregroundMatch[4] ? Number.parseInt(foregroundMatch[4], 16) : 255
  const channels = [1, 2, 3].map(index => {
    const foregroundChannel = Number.parseInt(foregroundMatch[index], 16)
    const backgroundChannel = Number.parseInt(backgroundMatch[index], 16)
    return Math.round(
      (foregroundChannel * alpha + backgroundChannel * (255 - alpha)) / 255,
    )
      .toString(16)
      .padStart(2, '0')
  })
  return `#${channels.join('')}`.toUpperCase()
}
