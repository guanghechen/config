import assert from 'node:assert/strict'
import test from 'node:test'

import { workspaceInsertIndex } from './command.mjs'

/**
 * Mirrors Herdr's workspace.move: insert before the item currently at
 * insertIndex, measured in the order before the move.
 *
 * @param {string[]} order
 * @param {number} index
 * @param {number} insertIndex
 * @returns {string[]}
 */
function move(order, index, insertIndex) {
  const next = [...order]
  const [item] = next.splice(index, 1)
  next.splice(insertIndex > index ? insertIndex - 1 : insertIndex, 0, item)
  return next
}

test('swaps a workspace with its neighbour', () => {
  const order = ['a', 'b', 'c']
  assert.deepEqual(move(order, 0, workspaceInsertIndex(3, 0, 'next')), ['b', 'a', 'c'])
  assert.deepEqual(move(order, 1, workspaceInsertIndex(3, 1, 'next')), ['a', 'c', 'b'])
  assert.deepEqual(move(order, 2, workspaceInsertIndex(3, 2, 'prev')), ['a', 'c', 'b'])
  assert.deepEqual(move(order, 1, workspaceInsertIndex(3, 1, 'prev')), ['b', 'a', 'c'])
})

test('wraps to the other end like move_tab_previous and move_tab_next', () => {
  const order = ['a', 'b', 'c']
  assert.deepEqual(move(order, 2, workspaceInsertIndex(3, 2, 'next')), ['c', 'a', 'b'])
  assert.deepEqual(move(order, 0, workspaceInsertIndex(3, 0, 'prev')), ['b', 'c', 'a'])
})

test('keeps the order of two workspaces consistent in both directions', () => {
  const order = ['a', 'b']
  assert.deepEqual(move(order, 0, workspaceInsertIndex(2, 0, 'next')), ['b', 'a'])
  assert.deepEqual(move(order, 0, workspaceInsertIndex(2, 0, 'prev')), ['b', 'a'])
  assert.deepEqual(move(order, 1, workspaceInsertIndex(2, 1, 'next')), ['b', 'a'])
  assert.deepEqual(move(order, 1, workspaceInsertIndex(2, 1, 'prev')), ['b', 'a'])
})
