(** The spreadsheet's second opinion (spreadsheet.md 6.4): Formualizer recalculates .xlsx bytes in
    memory, with its own parser and evaluator, and answers every formula cell's value. Nothing is
    written; the caller compares the values with those it cached. *)

type value =
  | Number of float
  | Text of string
  | Logical of bool
  | Error of string  (** Excel's error code, such as [#DIV/0!]. *)
  | Blank

type cell = { sheet : string; cell : string;  (** A1 reference, such as [B7]. *) value : value }

val run : ?now:int -> string list -> ((cell list, string) result list, string) result
(** [run workbooks]: for each workbook's bytes, its formula cells in sheet order, then row by row,
    or [Error why] with Formualizer's message when it refuses the package (a [<dimension>] smaller
    than the sheet's cells, a formula it cannot parse). One call for all, in parallel.

    [now] (Unix seconds, UTC; default 0, the Unix epoch) is the instant [TODAY()] and [NOW()]
    observe: Formualizer is linked without a system clock, so a workbook's answer never depends on
    when it is checked. The caller skips volatile cells when it compares. *)
