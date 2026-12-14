(* The one place deliverables reach the copy rules: listings, download pages and start guides hand
   their author-written blocks here, grouped by language so copy.machine reads each language's text
   as one. *)
open Lfm_base

type t = { text : string; at : Diagnostic.location; lang : string option }

let v ?lang ~at text = { text; at; lang }

let check ?copy blocks =
  (* A block handed twice (two editions of one language) is read once. *)
  let blocks =
    let kept = Hashtbl.create 16 in
    List.filter
      (fun (b : t) ->
        let k = (b.text, b.at, b.lang) in
        if Hashtbl.mem kept k then false
        else (
          Hashtbl.replace kept k ();
          true))
      blocks
  in
  let langs =
    List.fold_left
      (fun acc (b : t) -> if List.mem b.lang acc then acc else acc @ [ b.lang ])
      [] blocks
  in
  let seen = Hashtbl.create 16 in
  List.concat_map
    (fun lang ->
      Lfm_check.Text_check.check_blocks ?lang ?copy
        (List.filter_map
           (fun (b : t) ->
             if b.lang = lang && String.trim b.text <> "" then Some (b.text, b.at) else None)
           blocks))
    langs
  |> List.filter (fun (d : Diagnostic.t) ->
      let key = (d.location, d.message) in
      if Hashtbl.mem seen key then false
      else (
        Hashtbl.replace seen key ();
        true))

let%test "each language's blocks are read together, each finding once, at the author's line" =
  let at line = Diagnostic.file ~line "listing.md" in
  let found =
    check
      [
        v ~lang:"en" ~at:(at 3) "Unlock the power of your week with this game-changing planner.";
        v ~lang:"en" ~at:(at 3) "Unlock the power of your week with this game-changing planner.";
        v ~lang:"de" ~at:(at 9) "Ein schlichter Wochenplan für die Küchentür.";
      ]
  in
  found <> []
  && List.for_all (fun (d : Diagnostic.t) -> d.location = Some (at 3)) found
  && List.length found
     = List.length (List.sort_uniq compare (List.map (fun (d : Diagnostic.t) -> d.message) found))

let%test "plain factual text has nothing to report" =
  check
    [ v ~lang:"en" ~at:(Diagnostic.file "x") "Twelve pages, A4 and Letter, with a weekly rota." ]
  = []
