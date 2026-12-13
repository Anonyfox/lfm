(** Formulas in the syntax xlsx files store: English names with the prefixes newer functions need,
    commas between arguments, a dot as the decimal mark, quoted sheet names. Every app shows the
    formula in its own language from this. *)

val formula : ?row:int -> Ast.t -> string
(** Without the leading [=]. References for this row print at [row] (default 0); defined names as
    their names; numbers in their shortest round-trip form; parentheses only where precedence needs
    them, so the text parses back to the same tree. *)

val quote_sheet : string -> string
(** A sheet name as a reference writes it: [Log], ['Mein Budget'], ['AB1'] (a name that reads as a
    cell is quoted too), ['it''s']. *)
