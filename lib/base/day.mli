(** Calendar days (proleptic Gregorian, UTC): research dates, spreadsheet date serials and printed
    calendars all count with these. A day is a count of days since 1970-01-01, so days compare as
    integers; only {!of_ymd}, {!carry}, {!parse} and arithmetic on days make one. *)

type t = private int

val of_ymd : int -> int -> int -> t option
(** The day, when the year, month and day name a real one ([2026-02-30] does not). *)

val carry : int -> int -> int -> t
(** [carry year month day], with months and days past their range carried over as a calendar does:
    month 13 is January of the next year, day 0 the last of the month before. *)

val to_ymd : t -> int * int * int
(** Year, month (1 to 12) and day of the month. *)

val parse : string -> t option
(** [YYYY-MM-DD], exactly. *)

val to_string : t -> string
(** [YYYY-MM-DD]. *)

val add : t -> int -> t
(** [n] days later (earlier when negative). *)

val diff : t -> t -> int
(** [diff a b]: the days from [b] to [a]. *)

val add_years : t -> int -> t
(** The same day [n] years away; 29 February becomes 1 March in a common year. *)

val weekday : t -> int
(** 0 for Sunday to 6 for Saturday. *)

val iso_week : t -> int * int
(** The ISO 8601 week-numbering year and week (1 to 53): the week's Thursday decides the year. *)

val leap : int -> bool
val days_in_month : int -> int -> int

val today : unit -> t
(** Today in UTC. *)
