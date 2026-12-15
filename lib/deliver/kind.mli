(** The builder selected by a product folder. Several IDs may share one kind. *)
type t = Book | Paper | Printable | Spreadsheet | Document | Deck | Bundle

val all : t list
(** Discovery order, also used by a bundle with implicit units. *)

val name : t -> string
(** Stable spelling for folder prefixes, reports, skills and profiling. *)

val of_name : string -> t option
(** The exact kind name sent by a compile peer, without any product suffix. *)

val of_id : string -> t option
(** The exact name or a name followed by a hyphen and a readable suffix. *)

val unit_name : t -> string
(** Singular of the edition count label. Its plural is the JSON key. *)
