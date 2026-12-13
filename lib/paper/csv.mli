(** The data files charts are drawn from (rewrite/paper.md 3, 5): CSV as RFC 4180 writes it, read
    strictly. A header row names the columns; fields are separated by commas, quoted with double
    quotes (a quote inside doubled), and may hold commas and line breaks when quoted; records end in
    CRLF or LF. Numbers in data files use the point as decimal mark ([1.5], [-2], [3e-4]), whatever
    the paper's language: a comma is a separator here, never a decimal mark. *)

type problem = { line : int; column : int; message : string }
(** Where a problem is: line and column (characters) from 1, in the file. *)

type row = {
  line : int;  (** The line the record starts on. *)
  cells : string array;
  at : (int * int) array;  (** Where each field starts: line and column. *)
}

type t = { header : string array; rows : row list }
(** Every row has as many cells as the header: a short record is padded with empty cells, a long one
    cut, and both reported. *)

val parse : string -> t * problem list
(** The file read as far as it goes: a byte-order mark is skipped, a last line break is optional.
    Problems: no header, an empty or repeated column name, a quote inside an unquoted field, text
    after a closing quote, an unclosed quote, a blank line, a record with more or fewer fields than
    the header. Never raises. *)

val column : t -> string -> int option
(** The index of the column of that exact name. *)

val number : string -> float option
(** A data number: an optional sign, digits with at most one point, an optional exponent; spaces
    around it ignored. [None] for anything else, [1,5], [NaN] and [inf] included. *)

type kind =
  | Numeric  (** Every filled cell is a number, and at least one is filled. *)
  | Text  (** Some filled cell is not a number. *)
  | Blank  (** No cell is filled. *)

val kind : t -> int -> kind

val numbers : t -> int -> (int * float) list * problem list
(** The column's numbers, each with the line of its row; an empty cell is a missing value and
    skipped. Each other cell that is no number is a problem where the field starts, its message
    naming the cell and the column, and the decimal comma when that is what it is. *)

val write : string array list -> string
(** Records as RFC 4180 writes them, CRLF after each; a field is quoted when it holds a comma, a
    quote or a line break. *)
