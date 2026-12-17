; Derived from nvim-treesitter-textobjects 898ee30 (Apache-2.0; see licenses/nvim-treesitter-textobjects.txt).
(comment) @comment.outer

[
  (named_node)
  (grouping)
  (list)
] @block.outer

(program
  [
    (named_node)
    (grouping)
    (list)
  ] @statement.outer)

(parameters
  (_) @parameter.inner)
