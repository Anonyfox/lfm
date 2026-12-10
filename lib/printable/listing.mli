(** Listing images (rewrite/printable.md 7) for shops and bundles: 3000 × 2250 JPEGs, the product in
    their middle 900 CSS pixels so square and portrait crops keep it whole. In the order shops show
    them: the cover; everything included (up to 12 parts); a page or two of each part; the papers at
    true scale. Painted from the edition's own pages, captions in the printable's own font. *)

type image = { name : string; jpeg : string }

val shown : Build.edition -> int list
(** The pages (from 0) the images show, of the first edition: the cover, and the first two pages of
    each part. *)

val make :
  lang:string ->
  css:string option ->
  files:(Lfm_native.Style.file * string) list ->
  first:Build.edition * (int * string) list ->
  covers:(Edition.paper * string) list ->
  (image list, string) result
(** [first]: the first edition with its pages' JPEGs ({!shown}); [covers]: each paper's cover. [css]
    is printable.css: its [@font-face] rules give the captions the printable's font. *)

val preview_scale : page_height:float -> float
(** Device pixels per CSS pixel a page's image needs for the images to show it sharp: a page
    [page_height] CSS pixels tall shown at most as tall as the cover. *)

val max_images : int
(** Etsy's limit, the strictest of the shops': 20. *)
