(* [List.mem] and its kin compare through the runtime's structural comparison, a C call per element;
   on strings [String.equal] is one short loop. *)

let rec mem x = function [] -> false | y :: l -> String.equal x y || mem x l

let rec assoc_opt x = function
  | [] -> None
  | (k, v) :: l -> if String.equal x k then Some v else assoc_opt x l

let rec assoc x = function
  | [] -> raise Not_found
  | (k, v) :: l -> if String.equal x k then v else assoc x l

let rec mem_assoc x = function [] -> false | (k, _) :: l -> String.equal x k || mem_assoc x l

module Tbl = Hashtbl.Make (String)

let table l =
  let t = Tbl.create (2 * List.length l) in
  List.iter (fun (k, v) -> if not (Tbl.mem t k) then Tbl.add t k v) l;
  t

let%test "lookups answer as the standard library's do, the first of equal names" =
  let l = [ ("", 0); ("a", 1); ("href", 2); ("a", 3); ("hreflang", 4); ("\000", 5); ("", 6) ] in
  let keys = List.map fst l and t = table l in
  Tbl.length t = 5
  && List.for_all
       (fun x ->
         let found = List.assoc_opt x l in
         mem x keys = List.mem x keys
         && assoc_opt x l = found
         && Tbl.find_opt t x = found
         && mem_assoc x l = Option.is_some found
         && (match assoc x l with v -> Some v | exception Not_found -> None) = found)
       ("b" :: "hre" :: "\000\000" :: keys)
