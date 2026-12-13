(** A cell's content or a formula's result, and the conversions every operator and function shares:
    what arithmetic makes of text, what a comparison orders first, how a number reads as text. *)

type error =
  | Div0  (** [#DIV/0!] *)
  | Na  (** [#N/A] *)
  | Value  (** [#VALUE!] *)
  | Ref  (** [#REF!] *)
  | Name  (** [#NAME?] *)
  | Num  (** [#NUM!] *)
  | Null  (** [#NULL!] *)

type t =
  | Blank  (** An empty cell, or an omitted argument. *)
  | Number of float
  | Text of string
  | Logical of bool
  | Error of error
  | Array of grid  (** A rectangle: an area read, or an operation over one. *)

and grid = private {
  rows : int;
  cols : int;
  cells : t array;  (** Row by row; never an [Array] itself. *)
  mutable index : (string, int array) Hashtbl.t option;
      (** The positions of each folded text (blanks under [""]), built on the first *IFS lookup. A
          grid read once per book is shared by every formula reading it, so one index serves them
          all. Not for use across domains. *)
}

val grid : rows:int -> cols:int -> t array -> grid
(** [cells] has [rows * cols] values, none an [Array]. *)

val get : grid -> int -> int -> t
(** [get g r c], zero-based. *)

val positions : grid -> string -> int array
(** The cells whose folded text is the key, ascending; blanks under [""]. *)

val max_cells : int
(** 2^20: the most values one area or array operation makes. A formula over the whole grid is
    [#NUM!] instead of exhausting memory. *)

val max_text : int
(** 32,767: the longest text, in characters, a cell holds in Excel. *)

val code : error -> string
(** [#DIV/0!] and so on. *)

val codes : (string * error) list
(** Every error literal a formula may name. *)

val to_string : t -> string
(** As a test or a finding names a value: a number in the General format, text as it is, TRUE, the
    error's code, [{array}]. *)

val general : float -> string
(** The General format: up to 15 significant digits, no trailing zeros, no negative zero; exponent
    form ([1e+20]) for large and tiny numbers. *)

val fold : string -> string
(** The case-insensitive form texts are compared in. *)

val number_of_text : string -> float option
(** Text that reads as a number in every app: an optional sign, digits with one decimal point, an
    optional exponent, surrounding white space allowed. Not hexadecimal, infinity, NaN, digit
    separators, or anything out of range. *)

val text : string -> t
(** [Text s], or [#VALUE!] when [s] is longer than a cell holds. *)

val finite : float -> t
(** [Number f], or [#NUM!] where the apps overflow (infinite or NaN). *)

val to_number : t -> (float, error) result
(** As arithmetic converts: blank is 0, TRUE is 1, text that reads as a number is that number. *)

val to_text : t -> string
(** As [&] converts: a number in the General format, TRUE or FALSE, an array's first value. *)

val to_bool : t -> (bool, error) result
(** As IF reads a condition: blank is FALSE, a number is TRUE unless 0, text TRUE or FALSE in any
    case; other text is [#VALUE!]. *)

val compare : t -> t -> int
(** As comparisons order: numbers before text before logical values; text case-insensitively; a
    blank equals 0, [""] and FALSE. *)
