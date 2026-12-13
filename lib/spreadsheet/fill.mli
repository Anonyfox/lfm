(** An edition filled with one dataset (Go's book.go and compute): the inputs as the buyer would
    type them, every formula computed on demand by {!Book}, and the problems a dataset or a formula
    has. A dataset's table replaces the seed rows; tables it leaves out keep them. *)

module Key : Hashtbl.S with type key = string * int * int
(** Cells by sheet name, column and row. *)

type t = { layout : Layout.t; dataset : string; inputs : Value.t Key.t; book : Book.t }

val content : Layout.t -> Value.t Key.t -> string -> int -> int -> Book.content
(** What a cell holds: a typed input, a fixed text, a formula, or nothing. *)

val book_of : Layout.t -> (string -> int -> int -> Book.content) -> Book.t
(** A book over the layout's sheets, keeping whole table columns from their first read. *)

val fill : Layout.t -> Workbook.t -> string -> t * Workbook.problem list
(** [fill layout workbook dataset]: problems name the dataset's JSON path. *)

val value : t -> Layout.sheet -> int -> int -> Value.t
(** What a cell shows: a formula's result (a blank result is 0), an input, a text. *)

val of_raw : Workbook.raw -> typ:string -> lang:string -> (Value.t, string) result
(** A JSON value as a cell of a type: dates from [2026-10-01], numbers as they are, localized text
    in the edition's language. *)

val compute : t -> (string * Workbook.raw) list -> Workbook.problem list
(** Every formula of the book computed: errors (with Go's hint per code), circular references, list
    results, what the apps compute differently, and values that differ from [expect] (numbers within
    0.005). A formula shared by a table column is reported once. *)

val tolerance : float
(** 0.005: how far a computed number may be from its expected value. *)

val lookup : t -> string -> Value.t option
(** An expected cell: a named cell ([income]), a table cell ([log.amount[3]], the third data row) or
    [sheetkey!A1]. *)

val error_hint : Value.error -> string
