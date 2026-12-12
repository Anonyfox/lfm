(** The book as EPUB 3 (rewrite/book.md §7): XHTML chapters with front and back matter, navigation,
    EPUB Accessibility 1.1 metadata, stored in order with the mimetype first, the same bytes for the
    same book. Checked before it is written, as EPUBCheck would: every image, link and footnote
    resolves, ids are unique, the package names every file. *)

type part = {
  title : string;
  body : string;  (** XHTML from {!Markdown.render}. *)
  kind : [ `Chapter of int | `Front | `Back ];
}

type input = {
  lang : string;
  title : string;
  subtitle : string;
  author : string;
  publisher : string;
  isbn : string option;
  description : string;
  modified : string;  (** dcterms:modified, [2026-12-12T00:00:00Z]. *)
  parts : part list;
  images : (string * string) list;  (** Name under images/ and bytes. *)
  cover : string option;  (** The cover's name under images/. *)
  css : string;  (** The book's own CSS, after lfm's base. *)
  imprint : string list;
      (** The copyright page's lines, read last: the author and year, the publisher, the notice. *)
}

val write : input -> (string, string list) result
(** The EPUB's bytes, or the problems that would make stores refuse it. *)

val chapter_file : int -> string
(** [ch01.xhtml]: where chapter [n] lives in the package. *)

val words : string -> string * string * string * string
(** The language's words for chapter, contents, title page and start. *)
