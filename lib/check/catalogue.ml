open Lfm_base

let checks =
  List.concat
    [
      Html_rules.checks;
      Seo_rules.checks;
      A11y_rules.checks;
      Ux_rules.checks;
      Perf_rules.checks;
      Links_rules.checks;
      Commerce_rules.checks;
      Shell_rules.checks;
      Motion_rules.checks;
      Intensity_rules.checks;
      Cpu_rules.checks;
      Design_rules.checks;
      Design_machine.checks;
      Ground_rules.checks;
      Layout_rules.checks;
      Script_rules.checks;
      Lighthouse.checks;
      Font_rules.checks;
      Jsonld_rules.checks;
      Sharing_rules.checks;
      Copy_rules.checks;
      Concept_rules.checks;
      Image_rules.checks;
    ]

let engine = Engine.plan checks

let run_page p =
  let findings, ctx = Engine.run_ctx engine p in
  (findings, Site.summarize ctx)

let site ?sitemap summaries =
  Site.check summaries @ Site.alternates summaries
  @ match sitemap with Some xml -> Site.sitemap summaries xml | None -> []

let run_site_scored ?(par = Lfm_par.sequential) ?sitemap pages =
  let per = Lfm_par.map par run_page pages in
  ( List.concat_map fst per @ site ?sitemap (List.map snd per),
    List.map (fun (_, s) -> Site.page s) per )

let levels config =
  let t = Hashtbl.create 8 in
  (match config with
  | Some (`Assoc l) ->
      List.iter
        (fun (k, v) ->
          (* A fixed rule keeps its own level; the schema check reports the key. *)
          let fixed =
            match Rule_id.of_string k with
            | Ok id -> ( match Rule.find id with Some r -> Rule.fixed r | None -> false)
            | Error _ -> false
          in
          if not fixed then
            match v with
            | `String "off" -> Hashtbl.replace t k Page.Off
            | `String "warn" -> Hashtbl.replace t k (Page.On Severity.Warning)
            | `String "error" -> Hashtbl.replace t k (Page.On Severity.Error)
            | _ -> ())
        l
  | _ -> ());
  if Hashtbl.length t = 0 then fun _ -> None
  else fun id -> Hashtbl.find_opt t (Rule_id.to_string id)

let%test "config levels: off, warn, error; anything else is the default" =
  let l =
    levels (Some (`Assoc [ ("a.b", `String "off"); ("c.d", `String "warn"); ("e.f", `Int 1) ]))
  in
  l (Rule_id.v "a.b") = Some Page.Off
  && l (Rule_id.v "c.d") = Some (Page.On Severity.Warning)
  && l (Rule_id.v "e.f") = None
  && levels None (Rule_id.v "a.b") = None

let%test "config never changes a fixed rule's level" =
  let l =
    levels (Some (`Assoc [ ("concept.fidelity", `String "off"); ("design.mono", `String "off") ]))
  in
  l (Rule_id.v "concept.fidelity") = None && l (Rule_id.v "design.mono") = Some Page.Off

let%test "every family's checks are in the catalogue" =
  List.for_all
    (fun family -> List.for_all (fun c -> List.memq c checks) family)
    [
      Html_rules.checks;
      Seo_rules.checks;
      A11y_rules.checks;
      Ux_rules.checks;
      Perf_rules.checks;
      Links_rules.checks;
      Commerce_rules.checks;
      Shell_rules.checks;
      Motion_rules.checks;
      Intensity_rules.checks;
      Cpu_rules.checks;
      Design_rules.checks;
      Design_machine.checks;
      Ground_rules.checks;
      Layout_rules.checks;
      Script_rules.checks;
      Lighthouse.checks;
      Font_rules.checks;
      Jsonld_rules.checks;
      Sharing_rules.checks;
      Copy_rules.checks;
      Concept_rules.checks;
      Image_rules.checks;
    ]
  && List.length checks
     = List.length (List.sort_uniq compare (List.map (fun (c : Check.t) -> c.name) checks))

(* ── Paper ── *)

let on_paper = List.filter Check.on_paper checks

let%test "a check for screens only says why, and one judged on paper by another rule names it" =
  List.for_all
    (fun (c : Check.t) ->
      match c.media with
      | Check.Screen why -> String.length why >= 12
      | Check.Both | Check.Paper -> true)
    checks
  && List.length on_paper >= 4
