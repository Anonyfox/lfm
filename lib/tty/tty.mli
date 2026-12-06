(** What the terminal can show. Piped output is plain text; a terminal gets colour and clickable
    [file:line] links (section 7). [NO_COLOR] turns colour off everywhere. *)

type caps = { color : bool; links : bool }

val detect : Unix.file_descr -> caps
(** Capabilities of the given output, from [isatty], [TERM] and [NO_COLOR]. *)

val plain : caps
(** No colour, no links: pipes, files, [--json]. *)

type style = Bold | Dim | Red | Yellow | Green

val styled : caps -> style -> string -> string
(** The text in that style, or unchanged when the output has no colour. *)

val link : caps -> url:string -> string -> string
(** An OSC 8 hyperlink to [url] shown as the text, or the text alone without link support. *)
