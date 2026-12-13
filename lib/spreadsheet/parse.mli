(** Formulas as the file stores them: English function names, commas between arguments, a dot as the
    decimal mark. Placeholders in square brackets ([[Log.amount]], [[.amount]], [[income]]) name
    columns and cells by meaning; a resolver turns them into references for one edition. *)

type resolver = string -> (Ast.t, string) result
(** The placeholder's text without brackets to the reference (or text) it stands for. *)

val parse : ?resolve:resolver -> string -> (Ast.t, string) result
(** [src] may start with [=]. Precedence from loosest: comparisons, [&], [+ -], [* /], [^]
    (right-associative); a sign binds tighter than [^] ([-2^2] is 4) and [%] tighter still.
    References stay within column XFD and row 1048576; whole rows and columns ([A:A], [1:1]) are not
    taken. [_xlfn.] and [_xlws.] before a name are dropped. Functions outside {!Fn.all}, a wrong
    number of arguments, [;] between arguments, and a placeholder without a resolver are errors that
    say what to write instead. *)

val max_length : int
(** 8,192: the longest formula Excel takes, in characters. *)

val definable : string -> bool
(** Whether a name can be an Excel defined name (and so one in Sheets and LibreOffice): not a cell
    address ([tax1] is column TAX, row 1), not R1C1 notation, not a logical value, not a function's
    name. *)

val reference : string -> Ast.reference option
(** A plain cell reference such as [B4], [$A$1] or ['My sheet'!C3]: what a layout's positions are
    written as. *)
