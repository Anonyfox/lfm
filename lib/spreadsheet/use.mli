(** [spreadsheet.use] (rewrite/spreadsheet.md 6.3): what buyers do to a template, tried on it.

    - {b Inputs look like inputs.} Every input cell carries the input style and no formula cell
      does: buyers type where the tint is and nowhere else. (Errors.)
    - {b Rows grow without breaking.} A formula that reads part of a table column leaves out the
      rows a buyer fills past it; aggregates cover the table's prepared rows. A range that moves
      with its own row (a running total on the table's sheet) is exempt. (Errors.)
    - {b Wrong input stays local.} Each numeric input is set to text, then emptied, in the example
      (or the blank template); an error that reaches a total, a report or another row is a finding.
      Only the cells that depend on the input are computed again, from the dependency graph of every
      formula's references. (Warnings: measured on the corpus, see the spec.)

    "Clean when blank and with every dataset" is {!Fill.compute}'s, reported under
    [spreadsheet.formulas]. *)

type finding = { path : string; message : string; fix : string; warning : bool }

val check : Fill.t -> finding list
(** The book of the first edition filled with the example (or the blank template). *)

val static : Fill.t -> finding list
(** The input styles and the partial columns. *)

val wrong_input : ?slice:int * int -> Fill.t -> finding list
(** The perturbations; [slice (k, n)] tries every n-th input from the k-th, so parts can run on
    domains of their own, each with its own book. *)

val perturbations : Fill.t -> int
(** How many inputs the perturbation tries, for measuring. *)
