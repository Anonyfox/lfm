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
  let former t =
    match Rule_id.of_string t with
    | Ok i -> (
        match Rule.resolve i with (Rule.Renamed _ | Rule.Retired _) as f -> Some f | _ -> None)
    | Error _ -> None
  in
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
      | None when Option.is_some (former target) -> (
          match former target with
          | Some (Rule.Renamed rs) ->
              let names = Text.list_and (List.map id rs) in
              let settable = List.filter (fun r -> not (Rule.fixed r)) rs in
              let para s = String.concat "\n" (wrap 96 s) ^ "\n" in
              let body caps =
                para
                  (Printf.sprintf "%s is a former rule ID: lfm %s %s now." target
                     (if List.length rs = 1 then "calls it" else "reports it as")
                     names)
                ^ "\n" ^ listing rs caps ^ "\n"
                ^ para
                    (match settable with
                    | [] -> "Config cannot set it: it holds every page to lfm's process."
                    | [ r ] ->
                        Printf.sprintf
                          "In lfm.json, set the level of %s instead; lfm migrate moves a Go lfm \
                           project's level to it."
                          (id r)
                    | rs ->
                        Printf.sprintf
                          "In lfm.json, set the levels of %s instead; lfm migrate gives each the \
                           level a Go lfm project set."
                          (Text.list_and (List.map id rs)))
              in
              ( Some body,
                Report.make "rules" ~headline:target
                  ~data:
                    [
                      ( "former",
                        `Assoc [ ("id", `String target); ("now", `List (List.map rule_json rs)) ] );
                    ]
                  ~next:
                    (match rs with
                    | [ r ] -> Printf.sprintf "run lfm rules %s to explain it" (id r)
                    | _ -> "run lfm rules <id> to explain one of them") )
          | Some (Rule.Retired why) ->
              ( Some
                  (fun _ ->
                    String.concat "\n"
                      (wrap 96 (Printf.sprintf "%s is a retired rule ID. %s" target why))
                    ^ "\n"),
                Report.make "rules" ~headline:target
                  ~data:[ ("former", `Assoc [ ("id", `String target); ("retired", `String why) ]) ]
                  ~next:"remove it from lfm.json if it is still there" )
          | _ -> assert false)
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

let%test "every rule ID of Go lfm is a rule, or a former ID that says what became of it" =
  let go_ids =
    [
      "a11y.aria";
      "a11y.controls";
      "a11y.focus";
      "a11y.images";
      "a11y.link-purpose";
      "a11y.relationships";
      "assets.hint";
      "book.channels";
      "book.chapter";
      "book.concept";
      "book.copy";
      "book.evidence";
      "book.fonts";
      "book.images";
      "book.layout";
      "book.listing";
      "book.machine";
      "book.open";
      "book.pdf";
      "book.value";
      "build.stale";
      "bundle.channels";
      "bundle.listing";
      "bundle.warning";
      "commerce.checkout";
      "commerce.config";
      "commerce.discovery";
      "commerce.fields";
      "commerce.legal";
      "commerce.price";
      "commerce.secrets";
      "commerce.structured-data";
      "concept.defaults";
      "concept.evidence";
      "concept.fidelity";
      "concept.format";
      "concept.ground";
      "concept.open";
      "copy.actions";
      "copy.banned";
      "copy.comma-chain";
      "copy.cross-page";
      "copy.duplicate-sentence";
      "copy.emoji";
      "copy.filler";
      "copy.food-filler";
      "copy.german-dash";
      "copy.hype";
      "copy.internal-leak";
      "copy.machine";
      "copy.negative-list";
      "copy.placeholder";
      "copy.required";
      "copy.reveal";
      "copy.rhythm";
      "copy.superlative";
      "copy.tells";
      "copy.trailing-clause";
      "copy.triad";
      "copy.triplets";
      "copy.unsourced-number";
      "copy.vague-source";
      "deck.channels";
      "deck.concept";
      "deck.content";
      "deck.design";
      "deck.layout";
      "deck.listing";
      "design.arrows";
      "design.cards";
      "design.chrome";
      "design.defaults";
      "design.emoji";
      "design.eyebrows";
      "design.glass";
      "design.glow";
      "design.gradient-text";
      "design.ground";
      "design.hero";
      "design.kit";
      "design.media";
      "design.mono";
      "design.motion";
      "design.palette";
      "design.proof";
      "design.sections";
      "design.stats";
      "design.stripes";
      "design.surfaces";
      "design.type";
      "document.channels";
      "document.concept";
      "document.content";
      "document.design";
      "document.layout";
      "document.listing";
      "footer.duplicate";
      "html.client-shell";
      "html.compaction";
      "html.content-model";
      "html.document";
      "html.ids";
      "html.json";
      "html.references";
      "html.syntax";
      "jsonld.block";
      "jsonld.context";
      "jsonld.dropped";
      "jsonld.empty";
      "jsonld.faq";
      "jsonld.graph";
      "jsonld.identity";
      "jsonld.structure";
      "lighthouse.run";
      "links.behavior";
      "links.declared";
      "links.fragments";
      "links.literal";
      "links.registry";
      "links.syntax";
      "perf.budgets";
      "perf.font-assets";
      "perf.fonts";
      "perf.html-size";
      "perf.image-assets";
      "perf.images";
      "perf.inline-assets";
      "perf.video";
      "perf.viewport";
      "printable.channels";
      "printable.concept";
      "printable.layout";
      "printable.listing";
      "printable.pages";
      "release.browser";
      "release.critical";
      "release.layout";
      "release.lighthouse";
      "release.runtime";
      "release.validate";
      "research.balance";
      "research.format";
      "research.substance";
      "seo.content";
      "seo.headings";
      "seo.indexability";
      "seo.lastmod";
      "seo.metadata";
      "seo.sitemap";
      "seo.snippets";
      "seo.social";
      "sharing.card";
      "sharing.discord";
      "sharing.discovery";
      "sharing.farcaster";
      "sharing.media";
      "sharing.snapchat";
      "sharing.x-player";
      "spreadsheet.channels";
      "spreadsheet.compat";
      "spreadsheet.concept";
      "spreadsheet.listing";
      "spreadsheet.sheets";
      "template.empty";
      "template.inactive";
      "template.unused";
      "template.value";
      "ux.disclosures";
      "ux.forms";
      "ux.hidden-start";
      "ux.media";
      "ux.reduced-motion";
    ]
  in
  List.for_all
    (fun i ->
      match Rule.resolve (Rule_id.v i) with
      | Rule.Unknown ->
          print_endline ("not accounted for: " ^ i);
          false
      | _ -> true)
    go_ids

let%test "lfm rules explains a former ID: its successors, or why it retired" =
  let body (b, _) =
    match b with Some f -> Text.replace_all (f T.plain) ~sub:"\n" ~by:" " | None -> ""
  in
  let renamed = rules_report (Some "book.listing")
  and split = rules_report (Some "release.runtime")
  and retired = rules_report (Some "book.pdf") in
  Text.contains (body renamed) "book.listing is a former rule ID: lfm calls it deliver.listing now."
  && (snd renamed).next = "run lfm rules deliver.listing to explain it"
  && Text.contains (body split) "lfm reports it as script.error, script.console and script.request"
  && body retired = "book.pdf is a retired rule ID. lfm builds PDFs without Chrome. "
  && (snd retired).findings = []
