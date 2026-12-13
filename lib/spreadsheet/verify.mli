(** The native verifiers over the written files (rewrite/spreadsheet.md 6.4 and 6.5), each a plain
    function of the written files, which {!Deliverable.make} takes as its [verify] seam.

    - {b Second opinion} ([spreadsheet.compat]): Formualizer recalculates the bytes in memory and
      must agree with every cached value: numbers within a relative 1e-12, text, logical values and
      errors exactly; cells that depend on TODAY() are skipped. A blank answer agrees with a cached
      0 or empty text, which is what a formula landing on an empty cell shows.
    - {b Schema} ([spreadsheet.package]): every part validated by libxml2 against ECMA-376
      transitional and Microsoft's extension schemas. *)

type file = { name : string; bytes : string; written : Xlsx.t }

val second_opinion : today:int -> file list -> (string * string) list
(** Each disagreement as (file, message naming the cell, both values and the formula). [today] is
    the serial TODAY() was computed at. *)

val schema : file list -> (string * string) list
(** Each schema problem as (file, message naming the part, line and element). *)

val agree : Value.t -> Lfm_native.Recalc.value -> bool
