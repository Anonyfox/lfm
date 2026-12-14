type t = Photo | Generated | Illustration | Render | Screenshot

let all = [ Photo; Generated; Illustration; Render; Screenshot ]

let to_string = function
  | Photo -> "photo"
  | Generated -> "generated"
  | Illustration -> "illustration"
  | Render -> "render"
  | Screenshot -> "screenshot"

let of_string s =
  let s = String.lowercase_ascii (String.trim s) in
  List.find_opt (fun k -> to_string k = s) all

let%test "every kind reads back from its name, in any case; other words are none" =
  List.for_all (fun k -> of_string (" " ^ String.uppercase_ascii (to_string k)) = Some k) all
  && of_string "photograph" = None
  && of_string "" = None
