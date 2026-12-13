type cell = { col : int; row : int; abs_col : bool; abs_row : bool }
type reference = { sheet : string option; cell : cell; here : bool; name : string option }
type area = { sheet : string option; first : cell; last : cell }
type unary = Neg | Plus | Percent
type binary = Eq | Ne | Lt | Gt | Le | Ge | Concat | Add | Sub | Mul | Div | Pow

type t =
  | Num of float
  | Str of string
  | Bool of bool
  | Err of Value.error
  | Ref of reference
  | Area of area
  | Unary of unary * t
  | Binary of binary * t * t
  | Call of Fn.t * t option array

let max_cols = 16384
let max_rows = 1048576

let column_number letters =
  String.fold_left (fun n c -> (n * 26) + (Char.code c - Char.code 'A' + 1)) 0 letters

let column_name n =
  let rec go n acc =
    if n <= 0 then acc
    else
      let n = n - 1 in
      go (n / 26) (String.make 1 (Char.chr (Char.code 'A' + (n mod 26))) ^ acc)
  in
  go n ""

(* Decimal digits without C's printf, which string_of_int goes through: a workbook prints a row
   number for every cell. *)
let digits n =
  if n >= 0 && n < 10 then String.make 1 (Char.unsafe_chr (48 + n))
  else if n < 0 then string_of_int n
  else
    let len = ref 0 and k = ref n in
    while !k > 0 do
      incr len;
      k := !k / 10
    done;
    let b = Bytes.create !len in
    let k = ref n in
    for i = !len - 1 downto 0 do
      Bytes.unsafe_set b i (Char.unsafe_chr (48 + (!k mod 10)));
      k := !k / 10
    done;
    Bytes.unsafe_to_string b

let cell_name col row = column_name col ^ digits row

let symbol = function
  | Eq -> "="
  | Ne -> "<>"
  | Lt -> "<"
  | Gt -> ">"
  | Le -> "<="
  | Ge -> ">="
  | Concat -> "&"
  | Add -> "+"
  | Sub -> "-"
  | Mul -> "*"
  | Div -> "/"
  | Pow -> "^"

let precedence = function
  | Eq | Ne | Lt | Gt | Le | Ge -> 1
  | Concat -> 2
  | Add | Sub -> 3
  | Mul | Div -> 4
  | Pow -> 5

let%test "digits as string_of_int writes them" =
  List.for_all (fun n -> digits n = string_of_int n) [ 0; 7; 10; 99; 1048576; -3; max_int ]

let%test "column letters and numbers" =
  column_number "A" = 1
  && column_number "AA" = 27
  && column_number "XFD" = max_cols
  && column_name 27 = "AA"
  && column_name 16384 = "XFD"
  && cell_name 2 5 = "B5"
  && List.for_all (fun n -> column_number (column_name n) = n) [ 1; 26; 52; 702; 703; 16384 ]
