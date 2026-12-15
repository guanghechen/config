#!/usr/bin/env node

// Custom key commands for tmux bindings that Herdr has no built-in action for
// (see ~/.config/tmux/conf/keymap.tmux.conf). Kill actions run in a popup so
// they can ask first, like tmux confirm-before; swap-workspace needs
// workspace.move, which only the socket API exposes.

import { once } from 'node:events'
import net from 'node:net'
import path from 'node:path'
import readline from 'node:readline'
import { fileURLToPath } from 'node:url'

/**
 * Herdr's workspace.move inserts before the workspace currently at
 * insert_index, so stepping past the next neighbour skips two slots. Moving
 * past either end wraps the workspace to the other end, like move_tab_*.
 *
 * @param {number} count
 * @param {number} index
 * @param {'prev' | 'next'} direction
 * @returns {number}
 */
export function workspaceInsertIndex(count, index, direction) {
  if (direction === 'next') return index + 1 < count ? index + 2 : 0
  return index > 0 ? index - 1 : count
}

/**
 * @param {string} method
 * @param {Record<string, unknown>} params
 * @returns {Promise<any>}
 */
function request(method, params) {
  return new Promise((resolve, reject) => {
    const socket = net.createConnection(requireEnv('HERDR_SOCKET_PATH'))
    socket.on('error', reject)
    socket.on('close', () => reject(new Error(`${method}: connection closed without a response`)))
    readline.createInterface({ input: socket }).once('line', line => {
      socket.destroy()
      const response = JSON.parse(line)
      if (response.error) reject(new Error(`${method}: ${response.error.message}`))
      else resolve(response.result)
    })
    socket.write(`${JSON.stringify({ id: method, method, params })}\n`)
  })
}

/**
 * @param {string} name
 * @returns {string}
 */
function requireEnv(name) {
  const value = process.env[name]
  if (!value) throw new Error(`${name} is not set; run this from a Herdr custom command`)
  return value
}

/**
 * @param {string} prompt
 * @returns {Promise<boolean>}
 */
async function confirm(prompt) {
  process.stdout.write(`${prompt} (y/n) `)
  process.stdin.setRawMode(true)
  const [key] = await once(process.stdin, 'data')
  process.stdin.setRawMode(false)
  process.stdin.pause()
  // Like tmux confirm-before, only y confirms; any other key cancels.
  return key.toString('utf8').startsWith('y')
}

/**
 * @param {string} keepPaneId
 * @returns {Promise<void>}
 */
async function closeOtherPanes(keepPaneId) {
  const { layout } = await request('pane.layout', { pane_id: keepPaneId })
  for (const { pane_id } of layout.panes) {
    if (pane_id !== keepPaneId) await request('pane.close', { pane_id })
  }
}

/**
 * @param {string} workspaceId
 * @param {string} keepTabId
 * @returns {Promise<void>}
 */
async function closeOtherTabs(workspaceId, keepTabId) {
  const { tabs } = await request('tab.list', { workspace_id: workspaceId })
  for (const { tab_id } of tabs) {
    if (tab_id !== keepTabId) await request('tab.close', { tab_id })
  }
}

/**
 * @param {string} workspaceId
 * @param {'prev' | 'next'} direction
 * @returns {Promise<void>}
 */
async function swapWorkspace(workspaceId, direction) {
  const { workspaces } = await request('workspace.list', {})
  const order = workspaces.toSorted((a, b) => a.number - b.number).map(w => w.workspace_id)
  const index = order.indexOf(workspaceId)
  if (index < 0) throw new Error(`workspace not found: ${workspaceId}`)
  if (order.length < 2) return

  await request('workspace.move', {
    workspace_id: workspaceId,
    insert_index: workspaceInsertIndex(order.length, index, direction),
  })
}

/** @type {Record<string, (arg: string | undefined) => Promise<void>>} */
const ACTIONS = {
  'kill-pane': async () => {
    const paneId = requireEnv('HERDR_ACTIVE_PANE_ID')
    if (await confirm('Kill current pane?')) await request('pane.close', { pane_id: paneId })
  },
  'kill-other-panes': async () => {
    const paneId = requireEnv('HERDR_ACTIVE_PANE_ID')
    if (await confirm('Kill other panes?')) await closeOtherPanes(paneId)
  },
  'kill-tab': async () => {
    const tabId = requireEnv('HERDR_ACTIVE_TAB_ID')
    if (await confirm('Kill current tab?')) await request('tab.close', { tab_id: tabId })
  },
  'kill-other-tabs': async () => {
    const workspaceId = requireEnv('HERDR_ACTIVE_WORKSPACE_ID')
    const tabId = requireEnv('HERDR_ACTIVE_TAB_ID')
    if (await confirm('Kill other tabs?')) await closeOtherTabs(workspaceId, tabId)
  },
  'swap-workspace': async direction => {
    if (direction !== 'prev' && direction !== 'next') {
      throw new Error('swap-workspace expects prev or next')
    }
    await swapWorkspace(requireEnv('HERDR_ACTIVE_WORKSPACE_ID'), direction)
  },
}

const scriptPath = fileURLToPath(import.meta.url)

if (process.argv[1] && path.resolve(process.argv[1]) === scriptPath) {
  const [name = '', arg] = process.argv.slice(2)
  const action = ACTIONS[name]
  try {
    if (!action) throw new Error(`unknown action; expected one of: ${Object.keys(ACTIONS).join(', ')}`)
    await action(arg)
  } catch (error) {
    // Detached commands have no visible output, so surface failures the way the
    // tmux scripts use display-message.
    const message = error instanceof Error ? error.message : String(error)
    await request('notification.show', { title: `[${name}] ${message}` }).catch(() => {})
    console.error(message)
    process.exitCode = 1
  }
}
