(** UTF-8 text by code point: so "é" counts as one letter and a slice never cuts one in half.
    Invalid bytes pass through as single units. *)

val length : string -> int

val sub : string -> int -> int -> string
(** [sub s lo hi]: code points [lo] to [hi] (exclusive), clamped to the text. *)

val reverse : string -> string

val lowercase : string -> string
(** Simple case mapping for Latin (Basic, Latin-1, Extended-A), Greek and Cyrillic; other scripts
    unchanged. *)

val lower_cp : int -> int
(** One code point, as [lowercase] maps it. *)

val uppercase : string -> string

val trim : string -> string
(** Without leading and trailing whitespace as Python (and so Jinja) knows it, Unicode's included.
*)

val begins : char -> bool
(** Whether a byte begins a code point (is not a UTF-8 continuation byte): a column counts these. *)

val word : int -> bool
(** A letter or digit at a code point, for the copy rules: ASCII letters and digits, and every code
    point from Latin-1's letters on that is not punctuation, a symbol, an arrow or a pictograph. *)
