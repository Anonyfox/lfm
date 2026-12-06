(** The style model (6.5, section 13): pages styled by Blitz's Stylo cascade and laid out by Taffy,
    at each viewport in light and dark, read back as every element's resolved values (what
    [getComputedStyle] answers) for the properties asked, and its layout box. Fonts are the page's
    own and one bundled fallback, never the system's, so the answer depends only on the project. *)

type file = { url : string; data : string }
(** A file pages load (a stylesheet, a font), by its absolute URL. *)

type input = {
  html : string;  (** The page's bytes, UTF-8. *)
  base : string;  (** Its absolute URL: relative references resolve against it. *)
}

type doc
(** One page's styles. Elements are in document order, template contents in their place, as in lfm's
    trees. *)

val viewports : (int * int) list
(** Phone, tablet and desktop: 390×844, 768×1024, 1440×900. *)

val variants : int
(** Each viewport in light, then each in dark: variant [v] is viewport [v mod 3], dark when
    [v >= 3]. *)

val compute :
  ?par:Lfm_par.t ->
  ?files:file list ->
  props:string list ->
  ('k * input) list ->
  (('k * (doc, string) Stdlib.result) list, string) Stdlib.result
(** Every page in one call, styled in parallel. [files] are what the pages load (stylesheets,
    fonts), sent once for all of them. [props] are CSS property names; an unknown one is the outer
    [Error]. *)

val elements : doc -> int

val name : doc -> int -> string
(** The element's local name: [names] lets a reader check it walks the same tree. *)

val rendered : doc -> variant:int -> int -> bool
(** The element has a box in this variant: not inside [display: none], not template content. *)

val value : doc -> variant:int -> int -> int -> string
(** [value doc ~variant el prop]: the resolved value of the [prop]-th property asked; [""] when the
    element is not rendered. *)

val box : doc -> variant:int -> int -> float * float * float * float
(** The border box: x, y from the page's top left, width, height, in CSS pixels. *)
