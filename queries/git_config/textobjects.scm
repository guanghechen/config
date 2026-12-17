; Derived from nvim-treesitter-textobjects 898ee30 (Apache-2.0; see licenses/nvim-treesitter-textobjects.txt).
; assignments
(variable
  (_) @assignment.lhs @assignment.inner
  value: (_) @assignment.rhs) @assignment.outer

(variable
  value: (_) @assignment.inner)

; blocks
(section
  (section_header)
  (_)+ @block.inner) @block.outer

; comments
(comment) @comment.outer

; statements
(section
  (section_header)
  (_) @statement.outer)
