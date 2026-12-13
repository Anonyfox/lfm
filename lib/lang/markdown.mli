(** lfm's own Markdown, as documents (and later decks) are written in it: front matter, blocks with
    their source line, the [:::] directives, [==fields==] the buyer replaces, and the language's
    typography, so authors type plain text and every deliverable reads the same source the same way.

    This is the office profile: CommonMark as far as Go lfm's goldmark set-up read it (GFM tables
    and task lists, the typographer), plus lfm's directives and ties. The book profile ({!Book}) is
    another entry point over the same block and inline parser. Every scan is linear. *)

(** {1 The model} *)

type inline = {
  text : string;
  bold : bool;
  italic : bool;
  fill : bool;  (** a field the buyer replaces: [==…==], highlighted *)
  link : string option;
  break : bool;  (** a line break before the text *)
}
(** A run of text with one look. *)

val run : string -> inline
(** Plain text. *)

type item = { level : int;  (** 0 to 2 *) check : bool; checked : bool; inlines : inline list }
(** One list item; nested lists are flattened after their item, one level deeper. *)

type align = Left | Center | Right

type table = {
  align : align option list;  (** as written; [None] is decided by the column's content *)
  head : inline list list;
  rows : inline list list list;  (** each as many cells as the head *)
}

type size = Fit | Mm of float | Share of float  (** of the text width *)
type figure = { src : string; alt : string; size : size }
type field = { label : inline list; value : inline list }

type kind =
  | Para of inline list
  | Heading of int * inline list  (** level 1 to 3 *)
  | Title of inline list
  | Subtitle of inline list
  | List of { ordered : bool; items : item list }
  | Table of table
  | Image of figure
  | Page_break
  | Ornament
  | Box of block list
  | Columns of { cols : block list list; widths : float list }
      (** as many positive widths as columns *)
  | Form of field list
  | Signature of field list

and block = { kind : kind; line : int; center : bool }
(** [line]: the block's first line in the file, from 1. *)

type problem = { line : int; message : string; hint : string }
(** A defect in a source file, by its line from 1. *)

(** {1 Reading} *)

val lines : string -> string array
(** A source file's lines: a UTF-8 byte order mark dropped, CRLF read as LF. *)

type setting = { key : string; value : string; line : int }

val front_matter : string array -> setting list * int * problem list
(** The settings between the leading [---] lines, by lowercase key (a later key replaces an earlier
    one), in the order of their lines; values trimmed and stripped of double quotes. The second
    result is the index of the body's first line: 0 without front matter, every line when it is not
    closed. *)

val setting : string -> setting list -> setting option

val parse :
  ?first_line:int ->
  lang:string ->
  directives:string list ->
  string array ->
  block list * problem list
(** The blocks of a body whose first line is [first_line] (default 1) in its file. [lang]'s base
    picks the quotation marks; [directives] are the [:::] blocks allowed (title, columns, form,
    signature, center). Problems come in source order, each with Go lfm's message and hint. An
    unclosed directive is reported once and runs to the end of its enclosing block. *)

val read :
  lang:string -> directives:string list -> string -> setting list * block list * problem list
(** {!lines}, {!front_matter} and {!parse} of a whole file. *)

(** {1 The slides dialect} *)

type slide = {
  line : int;
      (** Its first block's line; without blocks, its notes' line, else the line of the [---] that
          opened it. *)
  body : block list;
  notes : block list;  (** Every [::: notes] block's content, in order. *)
}
(** One slide of a deck as written, before its title and layout are read from it. *)

val slide_directives : string list
(** title, columns, notes *)

val slides : ?first_line:int -> lang:string -> string array -> slide list * problem list
(** A deck's body, cut into slides before block parsing (rewrite/deck.md 4): a line [---] outside
    [:::] blocks and code fences starts the next slide, even right under text, so a deck has no
    setext heading under [---]; each part is then {!parse}d with {!slide_directives}. Another rule
    ([***], [___], [* * *], [- - -], [----]) or a [---] inside a [:::] block is a problem and reads
    as a blank line, never a slide break, page break, ornament or heading. A [::: notes] inside
    another [:::] block is a problem. Problems in line order. *)

val read_slides : lang:string -> string -> setting list * slide list * problem list
(** {!lines}, {!front_matter} and {!slides} of a whole deck file. *)

(** {1 Runs} *)

val plain : inline list -> string
(** The text of runs, a line break as ['\n']. *)

val fields : inline list -> inline list
(** [==…==] split out of each run as a field the buyer replaces, keeping the run's look. *)

val tie : string -> string
(** No-break spaces where a line must not break: a number and its unit or currency ([5 kg], [12 €]),
    abbreviations ([z. B.], [e. V.]), [§ 14], [Nr. 5] and dates ([1. Dezember]). *)

val html : Buffer.t -> inline list -> unit
(** Runs as HTML: [<br>] for breaks, then strong, em, a [fill] span and a link around the escaped
    text. *)

(** {1 Tables} *)

val numeric : table -> int -> bool
(** Whether every filled body cell of a column is a figure (an amount, a percentage, a quantity with
    a short unit; no-break spaces count as spaces), and one is. *)

val aligns : table -> align list
(** The columns' alignment: as written, else figures right and text left. *)

val widths : table -> float list
(** Shares of the table's width by the columns' longest lines (6 to 36 characters, plus 3), summing
    to 1. *)

(** {1 The book profile} *)

(** A chapter's Markdown as XHTML (rewrite/book.md §7), read by the same block and inline parser:
    [#] headings (the first level-one heading is the title, the rest one level deeper), paragraphs,
    [>] quotations, lists, scene breaks ([***], [---], [* * *], [___], under a paragraph too: no
    setext headings), images alone in their paragraph as figures, fenced code, footnote definitions
    ([[^1]: …], one line) closing the chapter in the order first referred to. No indented code (an
    indented line is a paragraph's), no HTML: comments are dropped, other HTML is text. Inline:
    emphasis, strong, code, links, autolinks, images, footnote references and the language's
    typography as Go lfm's books set it. Output is well-formed XHTML: every text escaped, every
    element closed. *)
module Book : sig
  type t = {
    title : string;  (** The first [#] heading's text, as written without [*], [_], [`]. *)
    body : string;  (** The XHTML of everything after it. *)
    images : string list;  (** Every image source, in order. *)
    links : string list;  (** Every link target, in order. *)
    ids : string list;  (** The ids it defines (footnotes and their references). *)
  }

  val render : lang:string -> string -> t

  val escape : string -> string
  (** Text for XHTML: ampersand, angle brackets and double quote as entities. *)
end

(** {1 Sample text} *)

type issue = { message : string; hint : string }

val sample : marks:string -> string -> issue list
(** What reads wrong in sample text a buyer judges a template by: filler names, a long run of
    capitals, an emoji or symbol other than [marks] (and © ® ™). One issue of each kind at most. *)
