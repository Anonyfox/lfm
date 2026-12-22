let rec mem (x : int) = function [] -> false | y :: l -> x = y || mem x l

module Tbl = Hashtbl.Make (struct
  type t = int

  let equal (a : int) b = a = b

  (* A table looks at the low bits: multiplying and folding brings every bit down there. *)
  let hash x =
    let h = x * 0x1E3779B97F4A7C15 in
    h lxor (h lsr 32) land max_int
end)

let pair a b = (a * (1 lsl 31)) + b

let%test "every pair is one key, either side of zero" =
  let side = [ -(1 lsl 30) + 1; -7; -1; 0; 1; 2; 48; (1 lsl 30) - 1 ] in
  let pairs = List.concat_map (fun a -> List.map (fun b -> (a, b)) side) side in
  let t = Tbl.create 4 in
  List.iter (fun (a, b) -> Tbl.replace t (pair a b) (a, b)) pairs;
  Tbl.length t = List.length pairs
  && List.for_all (fun (a, b) -> Tbl.find_opt t (pair a b) = Some (a, b)) pairs
  && mem 48 side
  && not (mem 3 side)
