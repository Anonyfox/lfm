type error = Div0 | Na | Value | Ref | Name | Num | Null

type t =
  | Blank
  | Number of float
  | Text of string
  | Logical of bool
  | Error of error
  | Array of grid

and grid = {
  rows : int;
  cols : int;
  cells : t array;
  mutable index : (string, int array) Hashtbl.t option;
}

let grid ~rows ~cols cells = { rows; cols; cells; index = None }
let get g r c = g.cells.((r * g.cols) + c)
let max_cells = 1 lsl 20
let max_text = 32767

let codes =
  [
    ("#DIV/0!", Div0);
    ("#N/A", Na);
    ("#VALUE!", Value);
    ("#REF!", Ref);
    ("#NAME?", Name);
    ("#NUM!", Num);
    ("#NULL!", Null);
  ]

let code = function
  | Div0 -> "#DIV/0!"
  | Na -> "#N/A"
  | Value -> "#VALUE!"
  | Ref -> "#REF!"
  | Name -> "#NAME?"
  | Num -> "#NUM!"
  | Null -> "#NULL!"

let fold = Lfm_base.Utf8.lowercase

let positions g key =
  let index =
    match g.index with
    | Some i -> i
    | None ->
        (* Reversed lists while collecting, arrays once done: a lookup then allocates nothing. *)
        let acc = Hashtbl.create 64 in
        let add k i =
          match Hashtbl.find_opt acc k with
          | Some l -> l := i :: !l
          | None -> Hashtbl.replace acc k (ref [ i ])
        in
        Array.iteri
          (fun i v -> match v with Blank -> add "" i | Text s -> add (fold s) i | _ -> ())
          g.cells;
        let index = Hashtbl.create (Hashtbl.length acc) in
        Hashtbl.iter (fun k l -> Hashtbl.replace index k (Array.of_list (List.rev !l))) acc;
        g.index <- Some index;
        index
  in
  match Hashtbl.find_opt index key with Some a -> a | None -> [||]

let general f =
  if f = 0. then "0" (* Excel has no negative zero *)
  else if Float.is_integer f && Float.abs f < 1e15 then Printf.sprintf "%.0f" f
  else Printf.sprintf "%.15g" f

let to_string = function
  | Blank -> ""
  | Number f -> general f
  | Text s -> s
  | Logical b -> if b then "TRUE" else "FALSE"
  | Error e -> code e
  | Array _ -> "{array}"

(* [+-]? (digits [. digits*] | . digits) ([eE] [+-]? digits)?, the whole string. *)
let numeric_syntax s =
  let n = String.length s in
  let digit i = i < n && s.[i] >= '0' && s.[i] <= '9' in
  let rec digits i = if digit i then digits (i + 1) else i in
  let i = if n > 0 && (s.[0] = '+' || s.[0] = '-') then 1 else 0 in
  let j = digits i in
  let int_digits = j > i in
  let j, frac_digits =
    if j < n && s.[j] = '.' then
      let k = digits (j + 1) in
      (k, k > j + 1)
    else (j, false)
  in
  if not (int_digits || frac_digits) then false
  else if j = n then true
  else if s.[j] = 'e' || s.[j] = 'E' then
    let k = if j + 1 < n && (s.[j + 1] = '+' || s.[j + 1] = '-') then j + 2 else j + 1 in
    digit k && digits k = n
  else false

let number_of_text s =
  let s = Lfm_base.Utf8.trim s in
  if not (numeric_syntax s) then None
  else match float_of_string_opt s with Some f when Float.is_finite f -> Some f | _ -> None

let text s = if Lfm_base.Utf8.length s > max_text then Error Value else Text s
let finite f = if Float.is_finite f then Number f else Error Num

let to_number = function
  | Blank -> Ok 0.
  | Number f -> Ok f
  | Logical b -> Ok (if b then 1. else 0.)
  | Text s -> ( match number_of_text s with Some f -> Ok f | None -> Error Value)
  | Error e -> Error e
  | Array _ -> Error Value

let rec to_text = function
  | Number f -> general f
  | Logical b -> if b then "TRUE" else "FALSE"
  | Text s -> s
  | Error e -> code e
  | Blank -> ""
  | Array g -> if Array.length g.cells > 0 then to_text g.cells.(0) else ""

let to_bool = function
  | Blank -> Ok false
  | Number f -> Ok (f <> 0.)
  | Logical b -> Ok b
  | Text s -> (
      match String.uppercase_ascii s with
      | "TRUE" -> Ok true
      | "FALSE" -> Ok false
      | _ -> Error Value)
  | Error e -> Error e
  | Array _ -> Error Value

let blank_like = function Text _ -> Text "" | Logical _ -> Logical false | _ -> Number 0.
let rank = function Number _ -> 0 | Text _ -> 1 | Logical _ -> 2 | _ -> 3

let compare a b =
  let a = match a with Blank -> blank_like b | v -> v in
  let b = match b with Blank -> blank_like a | v -> v in
  match (a, b) with
  | Text x, Text y -> String.compare (fold x) (fold y)
  | Number x, Number y -> if x < y then -1 else if x > y then 1 else 0
  | Logical x, Logical y -> Bool.compare x y
  | _ ->
      let ra = rank a and rb = rank b in
      if ra <> rb then ra - rb else 0

let%test "the General format: 15 digits, no trailing zeros, exponent at the ends" =
  general (1. /. 3.) = "0.333333333333333"
  && general 1e20 = "1e+20"
  && general (-0.) = "0"
  && general 1234567. = "1234567"
  && general 0.1 = "0.1"
  && general (0.1 +. 0.2) = "0.3"
  && general 1.5e-7 = "1.5e-07"

let%test "text reads as a number as the apps read it, and nothing more" =
  number_of_text " 12.5 " = Some 12.5
  && number_of_text "-.5e2" = Some (-50.)
  && number_of_text "5." = Some 5.
  && List.for_all
       (fun s -> number_of_text s = None)
       [ ""; "."; "inf"; "nan"; "0x10"; "1_000"; "1e"; "1e400"; "1.2.3"; "12 kg"; "+" ]

let%test "comparisons order numbers before text before logicals; blanks equal 0, \"\", FALSE" =
  compare (Number 5.) (Text "a") < 0
  && compare (Text "z") (Logical false) < 0
  && compare (Text "Food") (Text "fOOD") = 0
  && compare Blank (Number 0.) = 0
  && compare Blank (Text "") = 0
  && compare Blank (Logical false) = 0
  && compare (Number 1.) (Number 2.) < 0

let%test "the text index finds folded texts and blanks, in order" =
  let g = grid ~rows:4 ~cols:1 [| Text "Food"; Blank; Text "food"; Number 1. |] in
  positions g "food" = [| 0; 2 |] && positions g "" = [| 1 |] && positions g "x" = [||]
