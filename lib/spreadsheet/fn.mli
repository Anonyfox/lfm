(** The 67 functions every app computes alike (Excel 2016 and later, Microsoft 365, Excel for the
    web, Google Sheets, LibreOffice, Numbers). Anything else is refused with {!hint}. *)

type t =
  | SUM
  | AVERAGE
  | MIN
  | MAX
  | COUNT
  | COUNTA
  | COUNTBLANK
  | SUMIF
  | SUMIFS
  | COUNTIF
  | COUNTIFS
  | AVERAGEIF
  | AVERAGEIFS
  | MAXIFS
  | MINIFS
  | SUMPRODUCT
  | ROUND
  | ROUNDUP
  | ROUNDDOWN
  | ABS
  | INT
  | SQRT
  | MOD
  | POWER
  | IF
  | IFS
  | IFERROR
  | IFNA
  | AND
  | OR
  | NOT
  | CHOOSE
  | INDEX
  | MATCH
  | VLOOKUP
  | ROWS
  | ROW
  | DATE
  | YEAR
  | MONTH
  | DAY
  | WEEKDAY
  | ISOWEEKNUM
  | EOMONTH
  | EDATE
  | DAYS
  | TODAY
  | PMT
  | FV
  | NPER
  | LEN
  | LOWER
  | UPPER
  | TRIM
  | LEFT
  | RIGHT
  | MID
  | REPT
  | CONCATENATE
  | SUBSTITUTE
  | SEARCH
  | FIND
  | ISBLANK
  | ISNUMBER
  | ISTEXT
  | ISERROR
  | NA

val all : t list
(** Sorted by name. *)

val name : t -> string
(** Upper case, without prefix. *)

val of_name : string -> t option
(** An upper-case name without prefix. *)

val prefix : t -> string
(** What the file stores before the name: [_xlfn.] for the functions newer than Excel 2007 (MAXIFS,
    MINIFS, IFS, IFNA, ISOWEEKNUM, DAYS), else nothing. *)

val arity : t -> int * int option
(** The fewest arguments and the most ([None]: any number). *)

val check_arity : t -> int -> (unit, string) result
(** [Error "needs at least 2 arguments, has 1"] and the like. *)

val hint : string
(** The alternatives to the functions left out: INDEX/MATCH instead of XLOOKUP, SUMIFS or SUMPRODUCT
    instead of FILTER or QUERY, cell formats instead of TEXT. *)
