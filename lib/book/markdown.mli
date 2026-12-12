(** A chapter's Markdown as XHTML (rewrite/book.md §7): the book profile of lfm's Markdown, what
    books use and nothing more. Blocks: [#] headings, paragraphs, [>] quotations, [-] and [1.]
    lists, scene breaks ([***], [---], [* * *]), images on their own line, footnote definitions
    ([[^1]: …]); HTML comments are dropped. Inline: [*em*], [_em_], [**strong**], [`code`], links,
    images, footnote references, and the language's typography: quotes, dashes, ellipses. Output is
    well-formed XHTML: every text escaped, every element closed. *)

type t = {
  title : string;  (** The first [#] heading's text, plain. *)
  body : string;  (** The XHTML of everything after it. *)
  images : string list;  (** Every image source, as written. *)
  links : string list;  (** Every link target, as written. *)
  ids : string list;  (** The ids it defines (footnotes, headings). *)
}

val render : lang:string -> string -> t

val escape : string -> string
(** Text for XHTML: ampersand, angle brackets and double quote as entities. *)
