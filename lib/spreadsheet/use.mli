(** [spreadsheet.use] (rewrite/spreadsheet.md 6.3): what buyers do to a template, checked on it.

    - {b Inputs look like inputs.} Every input cell carries the input style and no formula cell
      does: buyers type where the tint is and nowhere else.
    - {b Rows grow without breaking.} A formula that reads part of a table column leaves out the
      rows a buyer fills past it; aggregates cover the table's prepared rows. A range that moves
      with its own row (a running total on the table's sheet) is exempt.

    Text typed into a number, money, percent or date input is refused by the file itself: the writer
    gives every such input a stop validation ({!Xlsx}), so it never reaches a total. "Clean when
    blank and with every dataset" is {!Fill.compute}'s, reported under [spreadsheet.formulas]. Every
    finding is an error. *)

type finding = { path : string; message : string; fix : string }

val check : Fill.t -> finding list
(** The book of the first edition filled with the example (or the blank template). *)
