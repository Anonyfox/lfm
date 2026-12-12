(** Text files read as the blocks a page would show (section 13), each with the line it starts on:
    what the copy rules and copy.machine check in a [.txt] or [.md] file. *)

type block = { text : string; line : int }

val of_text : string -> block list
(** Blocks between blank lines, hard-wrapped lines joined. *)

val paragraphs : string -> string list
(** The text between blank lines, as written: its lines kept, carriage returns dropped. *)

val of_markdown : string -> block list
(** Markdown's prose: headings and list items as blocks of their own, links as their text; front
    matter, code (fenced, indented, inline), quotations, tables, link definitions, images and HTML
    comments left out, as a page's would be. *)

val read : string -> block list
(** Everything a reader of a book's Markdown or HTML sees, block by block: as {!of_markdown}, but
    quotations, tables, image text and footnotes are read, indented lines are text, and there is no
    front matter; link targets, bare URLs, footnote marks, code, tags and comments are not read.
    Each block keeps its line breaks: what follows the [k]th one is on line [line + k]. *)
