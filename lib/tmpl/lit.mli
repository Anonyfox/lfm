(** Where the JS or CSS read so far has left off (5.5): in code, or inside a string, a template
    literal, a regular expression or a comment. A template value may only be printed in code. *)

type where = In_code | In_string | In_template | In_regex | In_comment
type t

val create : js:bool -> t
(** A tracker at the start of a script ([js]) or a stylesheet. CSS has no template literals, regular
    expressions or line comments. *)

val reset : t -> unit
val step : t -> char -> unit
val feed : t -> string -> unit

val where : t -> where
(** Where a value printed now would land. *)
