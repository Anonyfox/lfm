module V = Value

type t =
  | Str
  | Int
  | Float
  | Bool
  | None_
  | Markup
  | Unknown
  | List of t
  | Map of (string * t) list
  | Items of t

let rec of_value : V.t -> t = function
  | V.Str _ -> Str
  | V.Int _ -> Int
  | V.Float _ -> Float
  | V.Bool _ -> Bool
  | V.None_ -> None_
  | V.Markup _ -> Markup
  | V.List [] -> List Unknown
  | V.List (x :: xs) -> List (List.fold_left (fun acc y -> common acc (of_value y)) (of_value x) xs)
  | V.Map m -> Map (List.map (fun (k, v) -> (k, of_value v)) m)

and common a b =
  match (a, b) with
  | Map x, Map y ->
      Map
        (List.filter_map
           (fun (k, s) -> Option.map (fun t -> (k, common s t)) (List.assoc_opt k y))
           x)
  | List x, List y -> List (common x y)
  | (Int | Float), (Int | Float) -> if a = b then a else Float
  | x, y when x = y -> x
  | _ -> Unknown

let kind = function
  | Str -> V.describe `Str
  | Int -> V.describe `Int
  | Float -> V.describe `Float
  | Bool -> V.describe `Bool
  | None_ -> V.describe `None
  | Markup -> V.describe `Markup
  | List _ -> V.describe `List
  | Map _ -> V.describe `Map
  | Unknown -> "a value"
  | Items _ -> "a list of pairs"
