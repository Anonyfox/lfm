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

let table =
  [
    (ABS, "ABS", 1, Some 1, "");
    (AND, "AND", 1, None, "");
    (AVERAGE, "AVERAGE", 1, None, "");
    (AVERAGEIF, "AVERAGEIF", 2, Some 3, "");
    (AVERAGEIFS, "AVERAGEIFS", 3, None, "");
    (CHOOSE, "CHOOSE", 2, None, "");
    (CONCATENATE, "CONCATENATE", 1, None, "");
    (COUNT, "COUNT", 1, None, "");
    (COUNTA, "COUNTA", 1, None, "");
    (COUNTBLANK, "COUNTBLANK", 1, Some 1, "");
    (COUNTIF, "COUNTIF", 2, Some 2, "");
    (COUNTIFS, "COUNTIFS", 2, None, "");
    (DATE, "DATE", 3, Some 3, "");
    (DAY, "DAY", 1, Some 1, "");
    (DAYS, "DAYS", 2, Some 2, "_xlfn.");
    (EDATE, "EDATE", 2, Some 2, "");
    (EOMONTH, "EOMONTH", 2, Some 2, "");
    (FIND, "FIND", 2, Some 3, "");
    (FV, "FV", 3, Some 5, "");
    (IF, "IF", 1, Some 3, "");
    (IFERROR, "IFERROR", 2, Some 2, "");
    (IFNA, "IFNA", 2, Some 2, "_xlfn.");
    (IFS, "IFS", 2, None, "_xlfn.");
    (INDEX, "INDEX", 2, Some 3, "");
    (INT, "INT", 1, Some 1, "");
    (ISBLANK, "ISBLANK", 1, Some 1, "");
    (ISERROR, "ISERROR", 1, Some 1, "");
    (ISNUMBER, "ISNUMBER", 1, Some 1, "");
    (ISOWEEKNUM, "ISOWEEKNUM", 1, Some 1, "_xlfn.");
    (ISTEXT, "ISTEXT", 1, Some 1, "");
    (LEFT, "LEFT", 1, Some 2, "");
    (LEN, "LEN", 1, Some 1, "");
    (LOWER, "LOWER", 1, Some 1, "");
    (MATCH, "MATCH", 2, Some 3, "");
    (MAX, "MAX", 1, None, "");
    (MAXIFS, "MAXIFS", 3, None, "_xlfn.");
    (MID, "MID", 3, Some 3, "");
    (MIN, "MIN", 1, None, "");
    (MINIFS, "MINIFS", 3, None, "_xlfn.");
    (MOD, "MOD", 2, Some 2, "");
    (MONTH, "MONTH", 1, Some 1, "");
    (NA, "NA", 0, Some 0, "");
    (NOT, "NOT", 1, Some 1, "");
    (NPER, "NPER", 3, Some 5, "");
    (OR, "OR", 1, None, "");
    (PMT, "PMT", 3, Some 5, "");
    (POWER, "POWER", 2, Some 2, "");
    (REPT, "REPT", 2, Some 2, "");
    (RIGHT, "RIGHT", 1, Some 2, "");
    (ROUND, "ROUND", 2, Some 2, "");
    (ROUNDDOWN, "ROUNDDOWN", 2, Some 2, "");
    (ROUNDUP, "ROUNDUP", 2, Some 2, "");
    (ROW, "ROW", 0, Some 0, "");
    (ROWS, "ROWS", 1, Some 1, "");
    (SEARCH, "SEARCH", 2, Some 3, "");
    (SQRT, "SQRT", 1, Some 1, "");
    (SUBSTITUTE, "SUBSTITUTE", 3, Some 3, "");
    (SUM, "SUM", 1, None, "");
    (SUMIF, "SUMIF", 2, Some 3, "");
    (SUMIFS, "SUMIFS", 3, None, "");
    (SUMPRODUCT, "SUMPRODUCT", 1, None, "");
    (TODAY, "TODAY", 0, Some 0, "");
    (TRIM, "TRIM", 1, Some 1, "");
    (UPPER, "UPPER", 1, Some 1, "");
    (VLOOKUP, "VLOOKUP", 3, Some 4, "");
    (WEEKDAY, "WEEKDAY", 1, Some 2, "");
    (YEAR, "YEAR", 1, Some 1, "");
  ]

let all = List.map (fun (f, _, _, _, _) -> f) table

let infos =
  let h = Hashtbl.create 128 in
  List.iter (fun ((f, _, _, _, _) as i) -> Hashtbl.replace h f i) table;
  h

let info f = Hashtbl.find infos f

let name f =
  let _, n, _, _, _ = info f in
  n

let by_name =
  let h = Hashtbl.create 128 in
  List.iter (fun (f, n, _, _, _) -> Hashtbl.replace h n f) table;
  h

let of_name n = Hashtbl.find_opt by_name n

let prefix f =
  let _, _, _, _, p = info f in
  p

let arity f =
  let _, _, lo, hi, _ = info f in
  (lo, hi)

let check_arity f n =
  match arity f with
  | lo, _ when n < lo -> Error (Printf.sprintf "needs at least %d arguments, has %d" lo n)
  | _, Some hi when n > hi -> Error (Printf.sprintf "takes at most %d arguments, has %d" hi n)
  | _ -> Ok ()

let hint =
  "INDEX/MATCH instead of XLOOKUP, SUMIFS or SUMPRODUCT instead of FILTER or QUERY, and cell \
   formats instead of TEXT"

let%test "67 functions, the newer six with their file prefix" =
  List.length all = 67
  && List.filter (fun f -> prefix f <> "") all = [ DAYS; IFNA; IFS; ISOWEEKNUM; MAXIFS; MINIFS ]
  && List.for_all (fun f -> of_name (name f) = Some f) all
  && of_name "XLOOKUP" = None

let%test "arity: at least, at most" =
  check_arity ROUND 1 = Error "needs at least 2 arguments, has 1"
  && check_arity IF 4 = Error "takes at most 3 arguments, has 4"
  && check_arity SUM 255 = Ok ()
  && check_arity TODAY 0 = Ok ()
