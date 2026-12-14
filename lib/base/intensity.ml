type t = Restrained | Balanced | Immersive

let all = [ Restrained; Balanced; Immersive ]

let to_string = function
  | Restrained -> "restrained"
  | Balanced -> "balanced"
  | Immersive -> "immersive"

let of_string s = List.find_opt (fun t -> to_string t = s) all
let rank = function Restrained -> 0 | Balanced -> 1 | Immersive -> 2
let compare a b = Int.compare (rank a) (rank b)
let budgets = [ "cssKiB"; "jsKiB"; "imageKiB"; "videoKiB"; "firstScreenKiB" ]

(* Restrained is tighter than Go lfm's defaults, balanced keeps them, immersive pays for its media
   and motion (section 14). *)
let budget t key =
  let pick r b i = Some (match t with Restrained -> r | Balanced -> b | Immersive -> i) in
  match key with
  | "cssKiB" -> pick 20 20 40
  | "jsKiB" -> pick 30 50 150
  | "imageKiB" -> pick 1500 3000 6000
  | "videoKiB" -> pick 4000 8000 20000
  | "firstScreenKiB" -> pick 300 400 1000
  | _ -> None

let%test "budgets follow the level, never down as it rises" =
  List.for_all
    (fun k ->
      match (budget Restrained k, budget Balanced k, budget Immersive k) with
      | Some r, Some b, Some i -> r <= b && b <= i
      | _ -> false)
    budgets
  && budget Balanced "elements" = None

let%test "names round-trip, in order" =
  List.for_all (fun t -> of_string (to_string t) = Some t) all
  && of_string "loud" = None
  && List.sort compare (List.rev all) = all
