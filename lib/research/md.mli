(** The Markdown the research files and concept.md are written in, read line by line. *)

type problem = { line : int; message : string; hint : string }
(** A format problem at a line (from 1), with the fix. *)

val lines : string -> string array
(** The text's lines without endings, CRLF read as LF; problems are numbered from 1 into this. *)

val preview : string -> string
(** Trimmed, cut at 60 code points with an ellipsis. *)

val quote : string -> string
(** The preview in double quotes, for messages. *)

val cells : string -> string list
(** A table row's cells, trimmed, without the outer pipes. *)
