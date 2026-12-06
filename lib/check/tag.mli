(** Element names interned to small integers, so the walk dispatches through an array instead of
    comparing strings. Every HTML element has its own tag; any other name (custom elements, SVG and
    MathML's inner elements) is {!other}. *)

type t = private int

val other : t
(** Any name that is not an HTML element, [svg] or [math]. *)

val of_name : string -> t
(** The tag of a lowercase name. *)

val v : string -> t
(** The tag of a known name. Raises [Invalid_argument] on any other: rules name tags as constants,
    so a typo fails at start-up and in every test run. *)

val count : int
(** Tags are [0 .. count - 1]. *)

val to_int : t -> int
