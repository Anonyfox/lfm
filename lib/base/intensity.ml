type t = Restrained | Balanced | Immersive

let all = [ Restrained; Balanced; Immersive ]

let to_string = function
  | Restrained -> "restrained"
  | Balanced -> "balanced"
  | Immersive -> "immersive"

let of_string s = List.find_opt (fun t -> to_string t = s) all
let rank = function Restrained -> 0 | Balanced -> 1 | Immersive -> 2
let compare a b = Int.compare (rank a) (rank b)

let%test "names round-trip, in order" =
  List.for_all (fun t -> of_string (to_string t) = Some t) all
  && of_string "loud" = None
  && List.sort compare (List.rev all) = all
