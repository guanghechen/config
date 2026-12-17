---@meta

----------------------------------------------------------------------------------------------------
-- BoxPositionEnum
----------------------------------------------------------------------------------------------------

---@alias stl.t.BoxPositionEnum
---| "cursor"
---| "center"

---@class stl.e.IBoxPositionEnum
---@field public CURSOR                 "cursor"
---@field public CENTER                 "center"

----------------------------------------------------------------------------------------------------
-- LogLevelEnum
----------------------------------------------------------------------------------------------------

---@alias stl.t.LogLevelEnum
---| "TRACE"
---| "DEBUG"
---| "INFO"
---| "WARN"
---| "ERROR"

---@class stl.e.ILogLevelEnum
---@field public TRACE                  "TRACE"
---@field public DEBUG                  "DEBUG"
---@field public INFO                   "INFO"
---@field public WARN                   "WARN"
---@field public ERROR                  "ERROR"

----------------------------------------------------------------------------------------------------
-- NvimbarPositionEnum
----------------------------------------------------------------------------------------------------

---@alias stl.t.NvimbarPositionEnum
---| "f_sl"
---| "f_tl"
---| "f_wl"

---@class stl.e.INvimbarPositionEnum
---@field public F_SL                   "f_sl"
---@field public F_TL                   "f_tl"
---@field public F_WL                   "f_wl"

----------------------------------------------------------------------------------------------------
-- VimModeEnum
----------------------------------------------------------------------------------------------------

---@alias stl.t.VimModeEnum
---| "c"
---| "i"
---| "n"
---| "o"
---| "s"
---| "S"
---| "t"
---| "v"
---| "V"
---| "x"

---@class stl.e.IVimModeEnum
---@field public C                      "c"
---@field public I                      "i"
---@field public N                      "n"
---@field public O                      "o"
---@field public S                      "s"
---@field public S_LINE                 "S"
---@field public T                      "t"
---@field public V                      "v"
---@field public V_LINE                 "V"
---@field public X                      "x"

----------------------------------------------------------------------------------------------------
-- VimModeNameEnum
----------------------------------------------------------------------------------------------------

---@alias stl.t.VimModeNameEnum
---| "normal"
---| "visual"
---| "insert"
---| "terminal"
---| "nterminal"
---| "replace"
---| "confirm"
---| "command"
---| "select"

---@class stl.e.IVimModeNameEnum
---@field public NORMAL                 "normal"
---@field public VISUAL                 "visual"
---@field public INSERT                 "insert"
---@field public TERMINAL               "terminal"
---@field public NTERMINAL              "nterminal"
---@field public REPLACE                "replace"
---@field public CONFIRM                "confirm"
---@field public COMMAND                "command"
---@field public SELECT                 "select"

----------------------------------------------------------------------------------------------------
-- TabTypeEnum
----------------------------------------------------------------------------------------------------

---@alias stl.t.TabTypeEnum
---| "diffview_commits"
---| "diffview_workspace"
---| "maximize"
---| "normal"

---@alias stl.e.TabTypeEnum stl.t.TabTypeEnum

---@class stl.e.ITabTypeEnum
---@field public DIFFVIEW_COMMITS       "diffview_commits"
---@field public DIFFVIEW_WORKSPACE     "diffview_workspace"
---@field public MAXIMIZE               "maximize"
---@field public NORMAL                 "normal"

---@class stl.e.ITabTypeSet
---@field public ALL                    stl.t.TabTypeEnum[]
---@field public DIFFVIEW               stl.t.TabTypeEnum[]
---@field public DIFFVIEW_COMMITS       stl.t.TabTypeEnum[]
---@field public DIFFVIEW_WORKSPACE     stl.t.TabTypeEnum[]
---@field public MAXIMIZE               stl.t.TabTypeEnum[]
---@field public NAVIGABLE              stl.t.TabTypeEnum[]
---@field public NORMAL                 stl.t.TabTypeEnum[]

----------------------------------------------------------------------------------------------------
-- ToggleKeyEnum
----------------------------------------------------------------------------------------------------

---@alias stl.t.ToggleKeyEnum
---| "t0"
---| "t1"
---| "t2"
---| "t3"
---| "t4"
---| "t5"
---| "t6"
---| "t7"
---| "t8"
---| "t9"
---| "tb"
---| "th"
---| "tl"
---| "tp"
---| "tr"
---| "ts"
---| "tu"
---| "tz"

---@class stl.e.IToggleKeyEnum
---@field public SETTINGS               "t0"
---@field public SELECTED               "t1"
---@field public VIEWTYPE               "t2"
---@field public FOLDEMPTY              "t3"
---@field public FUZZY                  "t4"
---@field public CASE_SENSITIVE         "t5"
---@field public REGEX                  "t6"
---@field public EXCLUDE                "t7"
---@field public GITIGNORE              "t8"
---@field public REPLACE                "t9"
---@field public MATCH_FUZZY            "t1"
---@field public MATCH_CASE_SENSITIVE   "t2"
---@field public MATCH_REGEX            "t3"
---@field public BUFFER_ONLY            "tb"
---@field public HIDDEN                 "th"
---@field public MATCH_LIMIT            "tl"
---@field public PREVIEW                "tp"
---@field public REPLACE_MNEMONIC       "tr"
---@field public SCOPE                  "ts"
---@field public UNTRACKED              "tu"
---@field public DIFF_FOLDS             "tz"

----------------------------------------------------------------------------------------------------
-- WinTypeEnum
----------------------------------------------------------------------------------------------------

---@alias stl.t.WinTypeEnum
---| "ux:board"
---| "ux:cmdline"
---| "ux:diffview-panel"
---| "ux:explorer"
---| "ux:input"
---| "ux:notify"
---| "ux:picker-finder"
---| "ux:picker-preview"
---| "ux:picker-result"
---| "ux:popupmenu"
---| "ux:searcher-finder"
---| "ux:searcher-preview"
---| "ux:searcher-result"
---| "ux:select"
---| "ux:terminal"
---| "ux:textarea"
---| "ux:treesitter-context"
---| "ux:winpicker"
---| "ux:winsep"

---@alias stl.e.WinTypeEnum stl.t.WinTypeEnum

---@class stl.e.IWinTypeEnum
---@field public BOARD                  "ux:board"
---@field public CMDLINE                "ux:cmdline"
---@field public DIFFVIEW_PANEL         "ux:diffview-panel"
---@field public EXPLORER               "ux:explorer"
---@field public INPUT                  "ux:input"
---@field public NOTIFY                 "ux:notify"
---@field public PICKER_FINDER          "ux:picker-finder"
---@field public PICKER_PREVIEW         "ux:picker-preview"
---@field public PICKER_RESULT          "ux:picker-result"
---@field public POPUPMENU              "ux:popupmenu"
---@field public SEARCHER_FINDER        "ux:searcher-finder"
---@field public SEARCHER_PREVIEW       "ux:searcher-preview"
---@field public SEARCHER_RESULT        "ux:searcher-result"
---@field public SELECT                 "ux:select"
---@field public TERMINAL               "ux:terminal"
---@field public TEXTAREA               "ux:textarea"
---@field public TREESITTER_CONTEXT     "ux:treesitter-context"
---@field public WINPICKER              "ux:winpicker"
---@field public WINSEP                 "ux:winsep"
