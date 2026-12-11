open Lfm_base
module T = Lfm_tty.Tty
open Output

(* Words of [s] in lines of at most [width] characters (a word longer stands alone). *)
let wrap width s =
  let words = List.filter (( <> ) "") (String.split_on_char ' ' s) in
  let lines, last =
    List.fold_left
      (fun (lines, cur) w ->
        if cur = "" then (lines, w)
        else if Utf8.length cur + 1 + Utf8.length w > width then (cur :: lines, w)
        else (lines, cur ^ " " ^ w))
      ([], "") words
  in
  List.rev (if last = "" then lines else last :: lines)

let family r =
  let id = Rule_id.to_string (Rule.id r) in
  match String.index_opt id '.' with Some i -> String.sub id 0 i | None -> id

let level_name r = if Rule.severity r = Severity.Error then "error" else "warn"

let rule_json r =
  `Assoc
    [
      ("id", `String (Rule_id.to_string (Rule.id r)));
      ("family", `String (family r));
      ("level", `String (level_name r));
      ("summary", `String (Rule.summary r));
      ("help", Option.fold ~none:`Null ~some:(fun h -> `String h) (Rule.help r));
      ("fixed", `Bool (Rule.fixed r));
    ]

(* lfm rules [id|family]: the catalogue by family, one family, or one rule explained; the report and
   the text body that goes with it. *)
let rules_report target =
  let all =
    List.sort
      (fun a b -> compare (Rule_id.to_string (Rule.id a)) (Rule_id.to_string (Rule.id b)))
      (Rule.catalogue ())
  in
  let id r = Rule_id.to_string (Rule.id r) in
  let families = List.sort_uniq compare (List.map family all) in
  let listing rules caps =
    let w = 2 + List.fold_left (fun m r -> max m (String.length (id r))) 0 rules in
    String.concat "\n"
      (List.map
         (fun f ->
           let mine = List.filter (fun r -> family r = f) rules in
           T.styled caps T.Bold f ^ "\n"
           ^ String.concat ""
               (List.mapi
                  (fun _ r ->
                    (* A warning says so after its summary, within the width. *)
                    let warning = Rule.severity r = Severity.Warning in
                    let lines = wrap (96 - 4 - w - if warning then 7 else 0) (Rule.summary r) in
                    let tag = if warning then T.styled caps T.Dim " (warn)" else "" in
                    String.concat ""
                      (List.mapi
                         (fun k l ->
                           if k = 0 then
                             Printf.sprintf "    %-*s%s%s\n" w (id r) l
                               (if List.length lines = 1 then tag else "")
                           else
                             Printf.sprintf "    %*s%s%s\n" w "" l
                               (if k = List.length lines - 1 then tag else ""))
                         lines))
                  mine))
         (List.sort_uniq compare (List.map family rules)))
  in
  match target with
  | None | Some "" ->
      ( Some (listing all),
        Report.make "rules"
          ~headline:
            (Printf.sprintf "%d rules in %d families" (List.length all) (List.length families))
          ~data:[ ("rules", `List (List.map rule_json all)) ]
          ~next:"run lfm rules <id> to explain one, or lfm rules <family> for one family" )
  | Some target -> (
      match List.find_opt (fun r -> id r = target) all with
      | Some r ->
          let body caps =
            Rule.summary r ^ "\n\n"
            ^ Option.fold ~none:""
                ~some:(fun h -> String.concat "\n" (wrap 96 h) ^ "\n\n")
                (Rule.help r)
            ^
            if Rule.fixed r then
              Printf.sprintf
                "Level: %s, fixed. It holds every page to lfm's process, so config cannot change \
                 it; resolve what it reports.\n"
                (level_name r)
            else
              Printf.sprintf
                "Default: %s. Set its level (off, warn or error) under rules in lfm.json:\n\n\
                \  %s\n\n\
                 %s\n"
                (level_name r)
                (T.styled caps T.Bold (Printf.sprintf "\"rules\": {\"%s\": \"off\"}" target))
                (T.styled caps T.Dim
                   "In a site, lfm-root.json sets the levels; a page may only raise them.")
          in
          ( Some body,
            Report.make "rules" ~headline:target
              ~data:[ ("rule", rule_json r) ]
              ~next:
                (if Rule.fixed r then "fix what it reports"
                 else "fix what it reports, or set its level in lfm.json") )
      | None when List.mem target families ->
          let mine = List.filter (fun r -> family r = target) all in
          ( Some (listing mine),
            Report.make "rules"
              ~headline:(Printf.sprintf "%d %s rules" (List.length mine) target)
              ~data:[ ("rules", `List (List.map rule_json mine)) ]
              ~next:"run lfm rules <id> to explain one" )
      | None ->
          let near = Fuzzy.closest target (List.map id all @ families) in
          ( None,
            Report.make "rules"
              ~findings:
                [
                  Rule.report Cli_rules.usage
                    (Printf.sprintf "%s is no rule or family of lfm." (Text.quote target))
                    ~fix:
                      (match near with
                      | Some n -> Printf.sprintf "Did you mean %s? Run lfm rules for the list." n
                      | None -> "Run lfm rules for the list.");
                ]
              ~next:"run lfm rules for the catalogue" ))

let run ~json (p : Args.parsed) =
  let body, r = rules_report (match p.positionals with t :: _ -> Some t | [] -> None) in
  print_report ?body ~json ~strict:false r

let%test "lfm rules: the catalogue, a family, a rule explained, a near miss as a usage error" =
  let data r k = List.assoc_opt k r.Report.data in
  let count r = match data r "rules" with Some (`List l) -> List.length l | _ -> -1 in
  let _, all = rules_report None
  and _, links = rules_report (Some "links")
  and _, one = rules_report (Some "copy.tells")
  and _, miss = rules_report (Some "copy.tell") in
  count all = List.length (Rule.catalogue ())
  && count links > 0
  && count links < count all
  && (match data one "rule" with
    | Some (`Assoc f) -> List.assoc_opt "level" f = Some (`String "warn")
    | _ -> false)
  && exit_code ~strict:false miss = 2
  && List.exists (fun (d : Diagnostic.t) -> Text.contains d.fix "copy.tells") miss.findings

let%test "lfm rules never offers to switch off a fixed rule" =
  let body, r = rules_report (Some "concept.evidence") in
  let text = match body with Some b -> b T.plain | None -> "" in
  Text.contains text "fixed"
  && (not (Text.contains text "\"off\""))
  && (not (Text.contains r.next "lfm.json"))
  &&
  match List.assoc_opt "rule" r.data with
  | Some (`Assoc f) -> List.assoc_opt "fixed" f = Some (`Bool true)
  | _ -> false

let%test "a check that leaves paper to another rule names a rule that exists" =
  let exists id =
    match Rule_id.of_string id with Ok id -> Rule.find id <> None | Error _ -> false
  in
  List.for_all
    (fun (c : Lfm_check.Check.t) ->
      match c.media with
      | Lfm_check.Check.Screen why when String.starts_with ~prefix:"paper: " why ->
          let rest = String.sub why 7 (String.length why - 7) in
          let id = List.hd (String.split_on_char ',' (List.hd (String.split_on_char ' ' rest))) in
          exists id
      | _ -> true)
    Lfm_check.Catalogue.checks
