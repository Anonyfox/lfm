(** What the terminal can show. Piped output is plain text; a terminal gets colour and clickable
    [file:line] links (section 7). [NO_COLOR] turns colour off everywhere. *)

type caps = { color : bool; links : bool }

val detect : Unix.file_descr -> caps
(** Capabilities of the given output, from [isatty], [TERM] and [NO_COLOR]. *)

val plain : caps
(** No colour, no links: pipes, files, [--json]. *)

type style = Bold | Dim | Red | Yellow | Green

val printable : string -> string
(** Text from outside lfm (folder names, template text, config keys, messages quoting them) as it
    may reach a terminal: control characters other than the line break become ["?"], the C1 ones and
    bytes that are not UTF-8 included, so none can move the cursor, recolour or retitle it. *)

val styled : caps -> style -> string -> string
(** The text in that style, or unchanged when the output has no colour. *)

val link : caps -> url:string -> string -> string
(** An OSC 8 hyperlink to [url] shown as the text, or the text alone without link support. *)

(** The terminal, as only a system call tells it. *)

val width : Unix.file_descr -> int
(** The columns of the terminal on this descriptor; 0 when it is not one or the system does not say.
*)
