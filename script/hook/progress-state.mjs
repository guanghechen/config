// Gemini CLI runs one agent loop per session and names neither turns nor tool calls in
// hook input. A submitted prompt opens a turn and AfterAgent closes it; every wait ends
// with its turn. Questions are counted, since ask_user calls carry no identity.
const FRESH = { permission: false, questions: 0, ended: false }

export function advanceProgress(state, name, event) {
  if (name === "SessionStart") return { ...FRESH }
  if (name === "SessionEnd") return { ...FRESH, ended: true }
  if (state.ended) return state

  const next = { ...state }
  switch (name) {
    case "BeforeAgent":
      return { ...FRESH }
    case "BeforeModel":
      // The model is asked again only once the approval before it was answered.
      next.permission = false
      break
    case "Notification":
      if (event.notification_type === "ToolPermission") next.permission = true
      break
    case "BeforeTool":
      if (event.tool_name === "ask_user") next.questions += 1
      break
    case "AfterTool":
      if (event.tool_name === "ask_user") next.questions = Math.max(0, next.questions - 1)
      break
    case "AfterAgent":
      next.permission = false
      next.questions = 0
      break
  }
  return next
}

export function isWaiting(state) {
  return state.permission || state.questions > 0
}
