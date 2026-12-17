; Derived from nvim-treesitter-textobjects 898ee30 (Apache-2.0; see licenses/nvim-treesitter-textobjects.txt).
; inherits: ecma

(jsx_attribute) @attribute.outer

(jsx_attribute
  (property_identifier)
  (_
    (_) @attribute.inner))
