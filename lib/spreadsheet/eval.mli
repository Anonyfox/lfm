(** Computes a formula over an abstract workbook, as Excel computes it (the reference every buyer's
    app follows), within the limits fuzzing set: 2^20 values per area or array operation, 32,767
    characters per text, and [#NUM!] wherever a number would overflow. Never raises. *)

type source = {
  cell : string -> int -> int -> Value.t;
      (** [cell sheet col row]: a cell's value; a formula cell's computed value. An unknown sheet is
          [#REF!]. *)
  area : string -> int -> int -> int -> int -> Value.grid;
      (** [area sheet c1 r1 c2 r2] ([c1 <= c2], [r1 <= r2]): the rectangle row by row, which a
          workbook may keep and hand to every formula reading it. {!read_area} reads it cell by
          cell. *)
}

val read_area :
  (string -> int -> int -> Value.t) -> string -> int -> int -> int -> int -> Value.grid
(** The area through the [cell] function. *)

type ctx = {
  source : source;
  sheet : string;  (** The formula's sheet, for references without one. *)
  row : int;  (** The formula's row, for references to this row and ROW(). *)
  today : int;  (** The serial TODAY() returns. *)
  volatile : bool ref;  (** Set when the formula reads TODAY(): its value changes with the day. *)
  unportable : string -> unit;
      (** Receives what the formula does that the apps compute differently, such as joining TRUE
          into text, with the fix. *)
}

val eval : ctx -> Ast.t -> Value.t
(** The value of an expression: an empty cell read is [Blank], an area an [Array]. *)

val result : Value.t -> Value.t
(** What a cell holding the formula shows: a blank (=A1 on an empty cell, an INDEX landing on one)
    is 0, a number that overflowed [#NUM!]. *)

val formula : ctx -> Ast.t -> Value.t
(** [result (eval ctx n)]. *)
