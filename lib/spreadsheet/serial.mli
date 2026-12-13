(** Date serials: days since 30 December 1899, as Excel, Sheets and LibreOffice count from March
    1900 on (Excel's serials before then carry its 1900 leap-year bug; lfm refuses them). *)

type date = { year : int; month : int; day : int }

val first : int
(** 61, 1 March 1900: the first serial every app reads as the same date. *)

val last : int
(** 2958465, 31 December 9999: the last date Excel has. *)

val of_date : int -> int -> int -> int
(** [of_date year month day], with months and days past their range carried over as a calendar does:
    month 13 is January of the next year, day 0 the last of the month before. Proleptic Gregorian;
    any year. *)

val to_date : int -> date
(** The calendar date of a whole serial. *)

val weekday : int -> int
(** 0 for Sunday to 6 for Saturday. *)

val iso_week : int -> int
(** The ISO 8601 week number, 1 to 53. *)

val days_in_month : int -> int -> int
(** [days_in_month year month]. *)
