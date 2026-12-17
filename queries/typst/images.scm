; Derived from snacks.nvim (Apache-2.0; see licenses/snacks.nvim.txt).
(call
  (ident) @ident
  (#eq? @ident "image")
  (group (string) @image.src)
  (#offset! @image.src 0 1 0 -1)
) @image
