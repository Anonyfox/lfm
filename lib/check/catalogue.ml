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
      Cpu_rules.checks;
      Design_rules.checks;
      Ground_rules.checks;
      Layout_rules.checks;
      Script_rules.checks;
      Lighthouse.checks;
      Font_rules.checks;
      Jsonld_rules.checks;
      Sharing_rules.checks;
      Copy_rules.checks;
      Concept_rules.checks;
    ]

let engine = Engine.plan checks

let run_page p =
  let findings, ctx = Engine.run_ctx engine p in
  (findings, Site.summarize ctx)

let site ?sitemap summaries =
  Site.check summaries @ match sitemap with Some xml -> Site.sitemap summaries xml | None -> []

let run_site_scored ?(par = Lfm_par.sequential) ?sitemap pages =
  let per = Lfm_par.map par run_page pages in
  ( List.concat_map fst per @ site ?sitemap (List.map snd per),
    List.map (fun (_, s) -> Site.lighthouse s) per )

let run_site ?par ?sitemap pages = fst (run_site_scored ?par ?sitemap pages)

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
      Cpu_rules.checks;
      Design_rules.checks;
      Ground_rules.checks;
      Layout_rules.checks;
      Script_rules.checks;
      Lighthouse.checks;
      Font_rules.checks;
      Jsonld_rules.checks;
      Sharing_rules.checks;
      Copy_rules.checks;
      Concept_rules.checks;
    ]
  && List.length checks
     = List.length (List.sort_uniq compare (List.map (fun (c : Check.t) -> c.name) checks))

(* ── Paper ── *)

type medium = Paper | Shared of { rule : string; how : string } | Screen of string

(* Every check above, and what it means for a printable: run on the paper by this engine, judged
   by the same detector under the printable's own rule, or a matter of screens only. A check missing
   here fails the tests, so a new rule is decided for printables when it is added. *)
let media =
  let screen why names = List.map (fun n -> (n, Screen why)) names in
  let shared rule how n = (n, Shared { rule; how }) in
  [
    ("design", Paper);
    ("design.media", Paper);
    ("html.content-model", Paper);
    ("html.references", Paper);
    shared "printable.refs" "Ids: one id judgement, fragments decoded as browsers do" "html.ids";
    shared "printable.contrast" "Contrast: one threshold and ground judgement" "layout.contrast";
    shared "printable.text-size" "Text_size, at 10 pt on paper and 12 pt on the tablet"
      "layout.small-text";
    shared "printable.broken-words" "Word_break" "layout.broken-words";
    shared "printable.fonts" "Glyph_gaps; another of its fonts drawing them is layout.glyphs"
      "layout.glyphs";
    shared "printable.unsupported" "Frames.unsupported" "layout.unverified";
    shared "copy.tells" "Text_check.check_blocks: the copy engine, bans, placeholders, triplets                          and copy.machine" "copy";
    shared "copy.placeholder" "Text_check.check_blocks" "copy.placeholder";
    shared "printable.look" "the concept's palette and type, held per medium" "concept.fidelity";
    shared "printable.overflow" "content that does not fit its page" "layout.overflow";
    shared "printable.space" "an empty stretch of a page" "layout.empty";
  ]
  @ screen "lfm writes a printable's document, its charset and its head"
      [ "html.document doctype"; "html.document encoding"; "html.client-shell" ]
  @ screen "a printable has no scripts" [ "html.json"; "script.first-load"; "perf.script-demand" ]
  @ screen "search engines, social cards and structured data read the page that sells it"
      [ "seo.metadata"; "seo.robots"; "seo.headings"; "seo.content"; "seo.social";
        "jsonld.structure"; "jsonld.graph"; "jsonld.faq"; "sharing" ]
  @ screen "nothing on paper is interactive, focused or announced"
      [ "a11y.controls"; "a11y.relationships"; "a11y.aria"; "a11y.focus"; "a11y.link-purpose";
        "ux.forms"; "ux.disclosures details"; "ux.disclosures commands"; "ux.media";
        "ux.hidden-start"; "copy.actions"; "links.behavior"; "lighthouse" ]
  @ screen "the PDF does not tag images with their alt text yet" [ "a11y.images" ]
  @ screen "downloads, weight and motion are a screen's: a PDF embeds what it prints"
      [ "perf.html-size"; "perf.inline-assets"; "perf.images"; "perf.viewport"; "perf.budgets";
        "perf.image-assets"; "perf.video"; "perf.css-demand"; "perf.fonts"; "perf.font-assets";
        "ux.reduced-motion" ]
  @ screen "checkout and legal pages belong to the page that sells it"
      [ "commerce.legal"; "commerce.checkout" ]
  @ screen "screens scroll in frames; paper is judged page by page (printable.overflow,             printable.space, printable.safe-margin)"
      [ "layout.no-script"; "layout.no-script-words"; "layout.first-screen"; "layout.split";
        "layout.covered" ]
  @ screen "ruled lines and the sheet are a printable's job; its tints answer to printable.look"
      [ "design.ground" ]
[@@ocamlformat "disable"]

let on_paper = List.filter (fun (c : Check.t) -> List.assoc_opt c.name media = Some Paper) checks
let paper_engine = Engine.plan on_paper

let%test
    "every check is decided for paper: run there, shared under the printable's rule, or screen \
     only with a reason" =
  let names = List.map (fun (c : Check.t) -> c.name) checks in
  let decided = List.map fst media in
  List.for_all (fun n -> List.mem n decided) names
  && List.for_all (fun n -> List.mem n names) decided
  && List.length decided = List.length (List.sort_uniq compare decided)
  && List.for_all
       (fun (_, m) -> match m with Screen why -> String.length why > 20 | _ -> true)
       media
