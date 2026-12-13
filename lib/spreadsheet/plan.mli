(** deliverables/spreadsheet/concept.md (Go's concept.go): the buyer, the promise, the tabs and
    their jobs, the look.

    {v
    # Spreadsheet: <product name>
    ## Buyer      who it is for, and a "Not for:" line
    ## Promise
    ## Tabs       | Tab | Job |, one row per sheet key of workbook.json
    ## Look       Accent: #rrggbb
    ## Changelog  (optional)
    v} *)

type tab = { key : string; job : string; line : int }

type t = {
  name : string;
  buyer : string;
  promise : string;
  tabs : tab list;
  tabs_line : int;  (** The Tabs heading's line; 1 when absent. *)
  accent : string;  (** [#rrggbb], or [""] when the Look gives none. *)
}

val file : string
(** [concept.md] *)

val read : string -> t * (int * string * string) list
(** The plan and its problems, each (line, message, fix). *)

val check_tabs : t -> string list -> (int * string * string) list
(** The concept's Tabs held to the workbook's sheet keys: a sheet not planned, a tab not built. *)
