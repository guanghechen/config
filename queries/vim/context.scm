; From nvim-treesitter-context 67f432e (MIT License, Copyright romgrk; see licenses/nvim-treesitter-context.txt).
(if_statement
  (body) @context.end) @context

(elseif_statement
  (body) @context.end) @context

(else_statement
  (body) @context.end) @context

(function_definition
  (body) @context.end) @context

(while_loop
  (body) @context.end) @context

(for_loop
  (body) @context.end) @context

(try_statement
  (body) @context.end) @context

(catch_statement
  (body) @context.end) @context

(finally_statement
  (body) @context.end) @context
