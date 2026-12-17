import assert from 'node:assert/strict'
import { describe, it } from 'node:test'

import { hex2ansi256 } from './color.mjs'

describe('hex2ansi256', () => {
  it('caps light grays at the end of the grayscale ramp', () => {
    assert.equal(hex2ansi256('#EEEEEE'), 255)
    for (const hex of ['#F3F3F3', '#F6F6F6', '#F8F8F8']) {
      assert.equal(hex2ansi256(hex), 255, hex)
    }
    assert.equal(hex2ansi256('#F9F9F9'), 231)
    assert.equal(hex2ansi256('#FFFFFF'), 231)
  })

  it('keeps every gray within the 256-color palette', () => {
    for (let value = 0; value < 256; value += 1) {
      const hex = value.toString(16).padStart(2, '0').repeat(3)
      const code = hex2ansi256(hex)
      assert.ok(Number.isInteger(code) && code >= 16 && code <= 255, `${hex} -> ${code}`)
    }
  })

  it('maps other colors into the 6x6x6 cube', () => {
    assert.equal(hex2ansi256('#89B4FA'), 111)
    assert.equal(hex2ansi256('89b4fa'), 111)
  })

  it('rejects input that is not #RRGGBB', () => {
    for (const hex of ['#fff', '#89B4FA80', '#GGGGGG', '#12345', '']) {
      assert.throws(() => hex2ansi256(hex), TypeError, hex)
    }
  })
})
