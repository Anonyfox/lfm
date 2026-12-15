type t =
  | Str of string
  | Int of int
  | Float of float
  | Bool of bool
  | None_
  | List of t list
  | Map of (string * t) list
  | Markup of Html.node list

let truthy = function
  | Str s -> s <> ""
  | Markup l -> l <> []
  | Int i -> i <> 0
  | Float f -> f <> 0.
  | Bool b -> b
  | None_ -> false
  | List l -> l <> []
  | Map m -> m <> []

let describe = function
  | `Str -> "a string"
  | `Int -> "an integer"
  | `Float -> "a number"
  | `Bool -> "a boolean"
  | `None -> "none"
  | `List -> "a list"
  | `Map -> "a map"
  | `Markup -> "component HTML"

let kind = function
  | Str _ -> describe `Str
  | Int _ -> describe `Int
  | Float _ -> describe `Float
  | Bool _ -> describe `Bool
  | None_ -> describe `None
  | List _ -> describe `List
  | Map _ -> describe `Map
  | Markup _ -> describe `Markup

(* Json.shortest_float finds the significant digits. Display uses fixed
   point, while JSON switches to an exponent outside [-5,15]. Both keep
   a fractional part on integral values, even negative zero. *)
let decimal ~json f =
  if Float.is_integer f && Float.abs f < 1e15 then Printf.sprintf "%.1f" f
  else
    let sign = if Float.sign_bit f then "-" else "" in
    let s = Lfm_base.Json.shortest_float (abs_float f) in
    match String.index_opt s 'e' with
    | None -> sign ^ s ^ if Float.is_integer f then ".0" else ""
    | Some i ->
        let mantissa = String.sub s 0 i in
        let exponent = int_of_string (String.sub s (i + 1) (String.length s - i - 1)) in
        if json && (exponent < -5 || exponent > 15) then
          Printf.sprintf "%s%se%+d" sign mantissa exponent
        else
          let digits = String.concat "" (String.split_on_char '.' mantissa) in
          let pos = exponent + 1 and n = String.length digits in
          sign
          ^
          if pos <= 0 then "0." ^ String.make (-pos) '0' ^ digits
          else if pos >= n then digits ^ String.make (pos - n) '0' ^ ".0"
          else String.sub digits 0 pos ^ "." ^ String.sub digits pos (n - pos)

let float_text = decimal ~json:false
let json_text = decimal ~json:true

let%test "floats print as Jinja prints them" =
  float_text 8. = "8.0"
  && float_text 0.5 = "0.5"
  && float_text 0.1 = "0.1"
  && float_text (-2.25) = "-2.25"

(* A value as JSON; [None] for a value that has none: component HTML. *)
let rec to_json : t -> Lfm_base.Json.t option = function
  | Str s -> Some (`String s)
  | Int i -> Some (`Int i)
  | Float f -> Some (`Float f)
  | Bool b -> Some (`Bool b)
  | None_ -> Some `Null
  | List l ->
      Option.map
        (fun l -> `List l)
        (List.fold_right
           (fun x acc -> Option.bind acc (fun l -> Option.map (fun j -> j :: l) (to_json x)))
           l (Some []))
  | Map m ->
      Option.map
        (fun l -> `Assoc l)
        (List.fold_right
           (fun (k, x) acc ->
             Option.bind acc (fun l -> Option.map (fun j -> (k, j) :: l) (to_json x)))
           m (Some []))
  | Markup _ -> None
