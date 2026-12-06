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

(* Python's repr: the shortest text that reads back as the same float, with ".0" on integral values. *)
let float_text f =
  if Float.is_integer f && Float.abs f < 1e16 then Printf.sprintf "%.1f" f
  else
    let rec go p =
      let s = Printf.sprintf "%.*g" p f in
      if p >= 17 || float_of_string s = f then s else go (p + 1)
    in
    go 1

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
