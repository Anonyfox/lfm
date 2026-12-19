(* lfm check --rules: which findings a check reports, by family (seo) or rule ID (seo.headings); a
   leading "-" leaves one out. Reading the target is never filtered: a check that could not read
   its target must not pass for having nothing selected. *)
open Lfm_base

type t = { only : string list; without : string list }

let family id = match String.index_opt id '.' with Some i -> String.sub id 0 i | None -> id

let known () =
  let ids = List.map (fun r -> Rule_id.to_string (Rule.id r)) (Rule.catalogue ()) in
  (List.sort_uniq compare (List.map family ids), ids)

let parse value =
  let families, ids = known () in
  let items = List.filter (( <> ) "") (List.map String.trim (String.split_on_char ',' value)) in
  let bad =
    List.filter_map
      (fun item ->
        let name =
          if String.starts_with ~prefix:"-" item then String.sub item 1 (String.length item - 1)
          else item
        in
        if List.mem name families || List.mem name ids then None
        else
          Some
            (Rule.report Cli_rules.usage
               (Printf.sprintf "--rules names %s, which is no rule family or rule ID."
                  (Text.quote name))
               ~fix:
                 (match Fuzzy.closest ~max:3 name (families @ ids) with
                 | Some c -> Printf.sprintf "Did you mean %s?" c
                 | None -> "Name families such as seo,a11y, or rule IDs; lfm rules lists them.")))
      items
  in
  if items = [] then
    Error
      [
        Rule.report Cli_rules.usage "--rules names nothing."
          ~fix:"Name families such as seo,a11y, or leave one out with -design.";
      ]
  else if bad <> [] then Error bad
  else
    let neg, pos = List.partition (String.starts_with ~prefix:"-") items in
    Ok { only = pos; without = List.map (fun s -> String.sub s 1 (String.length s - 1)) neg }

let keeps t id =
  let names = [ id; family id ] in
  family id = "check"
  || (t.only = [] || List.exists (fun n -> List.mem n t.only) names)
     && not (List.exists (fun n -> List.mem n t.without) names)

(* The findings kept, and each family that had findings left out, as a skipped entry. *)
let apply t findings =
  let kept, left =
    List.partition (fun (d : Diagnostic.t) -> keeps t (Rule_id.to_string d.rule)) findings
  in
  let families =
    List.sort_uniq compare
      (List.map (fun (d : Diagnostic.t) -> family (Rule_id.to_string d.rule)) left)
  in
  (kept, List.map (fun f -> (f, "not selected by --rules")) families)

let%test "families and IDs select, a dash leaves out, and reading the target always reports" =
  let d id =
    Rule.report
      (Option.get (List.find_opt (fun r -> Rule_id.to_string (Rule.id r) = id) (Rule.catalogue ())))
      "m" ~fix:"f"
  in
  let ids = [ "seo.headings"; "a11y.images"; "design.cards"; "check.read" ] in
  let found = List.map d ids in
  let run v =
    match parse v with
    | Ok t ->
        let kept, skipped = apply t found in
        (List.map (fun (x : Diagnostic.t) -> Rule_id.to_string x.rule) kept, List.map fst skipped)
    | Error _ -> ([ "error" ], [])
  in
  run "seo,a11y.images" = ([ "seo.headings"; "a11y.images"; "check.read" ], [ "design" ])
  && run "-design" = ([ "seo.headings"; "a11y.images"; "check.read" ], [ "design" ])
  && run "seo,-seo.headings" = ([ "check.read" ], [ "a11y"; "design"; "seo" ])
  && fst (run "sneo") = [ "error" ]
  && fst (run " , ") = [ "error" ]
