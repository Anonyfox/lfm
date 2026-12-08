(** Calendar days (proleptic Gregorian, UTC): what research dates are. A day is a count of days
    since 1970-01-01, so days compare as integers; only {!of_ymd}, {!parse} and arithmetic on days
    make one. *)

type t = private int

val of_ymd : int -> int -> int -> t option
(** The day, when the year, month and day name a real one ([2026-02-30] does not). *)

val parse : string -> t option
(** [YYYY-MM-DD], exactly. *)

val to_string : t -> string
(** [YYYY-MM-DD]. *)

val add : t -> int -> t
(** [n] days later (earlier when negative). *)

val add_years : t -> int -> t
(** The same day [n] years away; 29 February becomes 1 March in a common year. *)

val today : unit -> t
(** Today in UTC. *)
