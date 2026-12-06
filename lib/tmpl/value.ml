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

let kind = function
  | Str _ -> "a string"
  | Int _ -> "an integer"
  | Float _ -> "a number"
  | Bool _ -> "a boolean"
  | None_ -> "none"
  | List _ -> "a list"
  | Map _ -> "a map"
  | Markup _ -> "markup"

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
      let items = List.map to_json l in
      if List.mem None items then None else Some (`List (List.map Option.get items))
  | Map m ->
      let items = List.map (fun (k, x) -> (k, to_json x)) m in
      if List.exists (fun (_, x) -> x = None) items then None
      else Some (`Assoc (List.map (fun (k, x) -> (k, Option.get x)) items))
  | Markup _ -> None
