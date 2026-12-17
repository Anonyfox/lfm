(** The book as EPUB 3 (rewrite/book.md §7): XHTML chapters with front and back matter, navigation,
    EPUB Accessibility 1.1 metadata, stored in order with the mimetype first, the same bytes for the
    same book. Checked before it is written, as EPUBCheck would and under its message IDs: every
    image, link and footnote resolves, ids are unique, the mimetype comes first, every manifest item
    is a file and every file a manifest item, the spine names only manifest items, the navigation
    document has a table of contents, and the CSS loads only files in the book. An NCX serves EPUB 2
    reading systems; embedded fonts are marked for Apple Books. *)

type part = {
  title : string;
  body : string;  (** XHTML from {!Lfm_lang.Markdown.Book.render}. *)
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
  assets : (string * string) list;
      (** The files the CSS loads (fonts), by the path it names them with from css/, and bytes. *)
  imprint : string list;
      (** The copyright page's lines, read last: the author and year, the publisher, the notice. *)
}

val write : input -> (string, string list) result
(** The EPUB's bytes, or the problems that would make stores refuse it, each starting with the
    EPUBCheck message ID it would raise ([RSC-007: ch01.xhtml shows ...]). *)

val css_urls : string -> string list
(** What a stylesheet loads: each [url(...)] target as written, data: URLs left out. *)

val ours : string -> bool
(** Whether a problem is the package's (PKG, OPF, RSC-001: its files, manifest, spine and
    navigation), which lfm writes, rather than a chapter's. *)

val words : string -> string * string * string * string
(** The language's words for chapter, contents, title page and start. *)
