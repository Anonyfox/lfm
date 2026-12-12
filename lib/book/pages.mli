(** The book in print (rewrite/book.md §7): the screen PDF (contents with page numbers, outline,
    links) and the paperback interior (mirrored margins, a gutter that grows with the page count as
    KDP asks, chapters on right-hand pages, an even page count), laid out by
    {!Lfm_native.Print.book}. Set in Lora, bundled (SIL Open Font License), unless the book's own
    CSS names its fonts. *)

val trims : (string * (float * float)) list
(** The trims lfm prints, in points: 5x8in, 5.5x8.5in, 6x9in, A5, A4, letter. *)

val default_trim : string

val font_face : string Lazy.t
(** The bundled Lora faces as CSS [@font-face] rules, with the fonts inline. *)

type part = { n : int; title : string; body : string  (** XHTML from {!Markdown.render}. *) }

type printed = {
  screen : string;
  paperback : string;
  pages : int;  (** The paperback's. *)
  x1a : Lfm_native.Print.x1a option;
      (** IngramSpark's interior from the same pages, when asked for: black and white,
          PDF/X-1a:2001. *)
}

val print :
  lang:string ->
  title:string ->
  subtitle:string ->
  author:string ->
  ?imprint:string list ->
  ?front:(string * string) list ->
  ?back:(string * string) list ->
  ?x1a:string ->
  base:string ->
  trim:string ->
  css:string ->
  part list ->
  (printed, string) result
(** [front] and [back] are the matter's parts, by title and XHTML: front before the contents,
    unnumbered; back after the last chapter, in the contents. [x1a]: IngramSpark's interior too,
    dated with this ISO 8601 UTC date (the book's source date), from the paperback's last pass. *)
