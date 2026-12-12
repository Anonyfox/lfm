(** UTF-8 text by code point: so "é" counts as one letter and a slice never cuts one in half.
    Invalid bytes pass through as single units. *)

val length : string -> int

val sub : string -> int -> int -> string
(** [sub s lo hi]: code points [lo] to [hi] (exclusive), clamped to the text. *)

val clip : int -> string -> string
(** [clip n s]: [s] when it has at most [n] code points, else its first [n - 1] and an ellipsis, so
    a message quotes a long text in [n] code points. *)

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

val decode : string -> int -> int * int
(** [decode s i]: the code point at byte [i] and its length in bytes; an invalid byte is U+FFFD of
    length 1. *)

val prev : string -> int -> int
(** [prev s i]: the byte where the code point before byte [i] starts ([0] at the start). *)

val code_points : string -> int array

val is_white : int -> bool
(** Python's whitespace, which [trim] strips: ASCII space, tab, line breaks, [\x0b], [\x0c],
    [\x1c]-[\x1f], and Unicode's spaces and line separators. *)

val begins : char -> bool
(** Whether a byte begins a code point (is not a UTF-8 continuation byte): a column counts these. *)

val word : int -> bool
(** A letter or digit at a code point, for the copy rules: ASCII letters and digits, and every code
    point from Latin-1's letters on that is not punctuation, a symbol, an arrow or a pictograph. *)

val quote_mark : int -> bool
(** A mark that opens or closes a quotation, whatever the language: straight and curly double
    quotes, the low German opener, single and double guillemets. Not the single curly quotes, which
    are apostrophes too. *)
