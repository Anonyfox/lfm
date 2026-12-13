(** The .docx writer (rewrite/document.md 6): one document on one paper as WordprocessingML whose
    look lives in Word's own styles, numbering and theme, with the theme's faces embedded. Every
    element is written in ECMA-376 transitional schema order as it is made, so Word never meets one
    out of order; flowing text and borderless tables only, never text boxes. Deterministic: the same
    input is the same bytes. *)

type embedded
(** The faces of a set's families, obfuscated with their family's key and deflated once, for every
    .docx of a compile. Immutable: domains share it. *)

val embed : Lfm_office.Fonts.t -> families:string list -> embedded
(** Each family's regular, bold, italic and bold italic face that allows embedding (the first of
    each slot), obfuscated with {!Lfm_office.Sfnt.font_key} and deflated in one call. A family
    without faces is still named in the font table, with nothing embedded. *)

val write :
  metrics:Lfm_office.Theme.metrics ->
  embedded:embedded ->
  pictures:(string, Lfm_office.Images.picture) Hashtbl.t ->
  product:string ->
  seller:string ->
  Source.t ->
  string
(** The .docx bytes of a document laid out by [metrics] (theme and paper): styles, numbering,
    settings with the language's separators, the font table with its embedded faces, the theme part,
    core and app properties, headers and footers with PAGE and NUMPAGES fields, and the pictures
    [pictures] holds by source (a source it lacks is left out). [product] is the subject and
    [seller] the author the file's properties name. *)
