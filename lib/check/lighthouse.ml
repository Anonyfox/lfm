(* Lighthouse's four category scores (6.5, tier 3), reported straight, without a browser:
   performance from Lantern's metrics on the load lfm knows (the style model's [metrics]), scored
   with Lighthouse's own log-normal curves and weights on its mobile settings; accessibility, best
   practices and SEO from Lighthouse 13's audit lists and weights, each audit answered by lfm's DOM,
   cascade, layout and script facts (ARIA tables from axe-core, as Lighthouse runs it). A failing
   audit is the warning lighthouse.<audit-id>; a metric outside the mobile good range is too. *)
open Lfm_base
open Lighthouse_audit
open Lighthouse_scoring
module S = Lfm_native.Style

let audits = Lighthouse_accessibility.audits @ Lighthouse_practices.audits @ Lighthouse_seo.audits

(* Each audit lfm judges and each metric a rule of its own, a warning; config sets them all at once
   as lighthouse. *)
let judged = List.filter (fun a -> Option.is_some a.judge) audits

let rule_of =
  let t = Hashtbl.create 100 in
  List.iter
    (fun a ->
      if not (Hashtbl.mem t a.id) then
        Hashtbl.replace t a.id
          (Rule.define ("lighthouse." ^ a.id) ~severity:Severity.Warning
             (if String.ends_with ~suffix:"." a.title then a.title else a.title ^ ".")
             ~help:
               (Printf.sprintf
                  "Warns when Lighthouse's %s audit (%s) would fail on the page: %s lfm answers it \
                   from the page's markup, styles, layout and scripts, as Lighthouse 13 judges it, \
                   and counts it into the %s score the report shows. %s"
                  a.id
                  (match a.category with
                  | Accessibility -> "accessibility"
                  | Best_practices -> "best practices"
                  | Seo -> "SEO")
                  (String.uncapitalize_ascii a.title ^ " is not met.")
                  (match a.category with
                  | Accessibility -> "accessibility"
                  | Best_practices -> "best-practices"
                  | Seo -> "SEO")
                  a.fix)))
    judged;
  List.iter
    (fun m ->
      Hashtbl.replace t m.mid
        (Rule.define ("lighthouse." ^ m.mid) ~severity:Severity.Warning
           (Printf.sprintf "%s is in Lighthouse's good range on its mobile settings." m.acronym)
           ~help:
             (Printf.sprintf
                "Warns when the page's %s, simulated as Lighthouse simulates it (Lantern, slow 4G \
                 and a 4x slower CPU) on the load lfm knows, is above %s: Lighthouse scores it \
                 under 0.9 and it weighs %g of the performance score. %s"
                m.acronym
                (match m.unit_ with
                | `Ms -> Printf.sprintf "%.1f s" (m.p10 /. 1000.)
                | `Score -> Printf.sprintf "%g" m.p10)
                m.mweight m.mfix)))
    metrics_table;
  Hashtbl.find t

let rules =
  List.map (fun a -> rule_of a.id) judged @ List.map (fun m -> rule_of m.mid) metrics_table

let rules = List.sort_uniq (fun a b -> compare (Rule.id a) (Rule.id b)) rules

(* ── Scores ── *)

type outcome = Passed | Not_applicable | Failed of string list

type audit_result = {
  audit : string;
  group : [ `Accessibility | `Best_practices | `Seo ];
  aweight : float;
  atitle : string;
  afix : string;
  outcome : outcome;
}

type metric_result = {
  metric : string;
  short : string;
  mtitle : string;
  measured : float;
  mscore : float;
  share : float;
  milliseconds : bool;
  advice : string;
}

type scores = {
  performance : int option;
  accessibility : int option;
  best_practices : int option;
  seo : int option;
  metrics : S.metrics option;
  audits : audit_result list;
}

let metric_title = function
  | "first-contentful-paint" -> "First Contentful Paint"
  | "largest-contentful-paint" -> "Largest Contentful Paint"
  | "total-blocking-time" -> "Total Blocking Time"
  | "cumulative-layout-shift" -> "Cumulative Layout Shift"
  | "speed-index" -> "Speed Index"
  | m -> m

let metric_results (m : S.metrics) =
  List.map
    (fun (x : metric) ->
      {
        metric = x.mid;
        short = x.acronym;
        mtitle = metric_title x.mid;
        measured = x.value m;
        mscore = log_normal ~p10:x.p10 ~median:x.median (x.value m);
        share = x.mweight;
        milliseconds = x.unit_ = `Ms;
        advice = x.mfix;
      })
    metrics_table

let verdicts =
  Ctx.Fact.v "lighthouse.verdicts" (fun c ->
      List.map
        (fun a ->
          ( a,
            match a.judge with
            | Some judge -> Lfm_base.Prof.tally ("audit " ^ a.id) (fun () -> judge c)
            | None -> Pass ))
        audits)

let category_score c cat =
  let vs = List.filter (fun (a, _) -> a.category = cat) (Ctx.Fact.get c verdicts) in
  let weight, sum =
    List.fold_left
      (fun (w, s) (a, v) ->
        match v with
        | Na -> (w, s)
        | Pass -> (w +. a.weight, s +. a.weight)
        | Fail _ -> (w +. a.weight, s))
      (0., 0.) vs
  in
  if weight = 0. then None
  else Some (Float.to_int (Float.round (two_decimals (sum /. weight) *. 100.)))

let scores_fact =
  Ctx.Fact.v "lighthouse.scores" (fun c ->
      let metrics =
        match Ctx.styles c with Some d -> Result.to_option (S.metrics d) | None -> None
      in
      {
        performance =
          Option.map
            (fun m ->
              let w = List.fold_left (fun a x -> a +. x.mweight) 0. metrics_table in
              let s =
                List.fold_left (fun a x -> a +. (x.mweight *. metric_score m x)) 0. metrics_table
              in
              Float.to_int (Float.round (two_decimals (s /. w) *. 100.)))
            metrics;
        accessibility = (if Styles.available c then category_score c Accessibility else None);
        best_practices = (if Styles.available c then category_score c Best_practices else None);
        seo = category_score c Seo;
        metrics;
        audits =
          (let d = Ctx.dom c in
           List.map
             (fun ((a : audit), v) ->
               {
                 audit = a.id;
                 group =
                   (match a.category with
                   | Accessibility -> `Accessibility
                   | Best_practices -> `Best_practices
                   | Seo -> `Seo);
                 aweight = a.weight;
                 atitle = a.title;
                 afix = a.fix;
                 outcome =
                   (match v with
                   | Na -> Not_applicable
                   | Pass -> Passed
                   | Fail items ->
                       Failed
                         (List.map
                            (fun (el, what) ->
                              match el with
                              | Some i when i >= 0 && i < Dom.length d ->
                                  Dom.label d i ^ ": " ^ what
                              | _ -> what)
                            items));
               })
             (Ctx.Fact.get c verdicts));
      })

let scores c = Ctx.Fact.get c scores_fact

let none =
  {
    performance = None;
    accessibility = None;
    best_practices = None;
    seo = None;
    metrics = None;
    audits = [];
  }

let check =
  Check.page "lighthouse"
    ~media:(Check.Screen "nothing on paper is interactive, focused or announced") rules (fun c ->
      (match (scores c).metrics with
      | Some m ->
          List.iter
            (fun x ->
              if metric_score m x < 0.9 then
                Ctx.report c (rule_of x.mid)
                  (Printf.sprintf
                     "%s is %s on Lighthouse's mobile simulation; good is %s or less (score %.2f)."
                     x.acronym
                     (match x.unit_ with
                     | `Ms -> Printf.sprintf "%.1f s" (x.value m /. 1000.)
                     | `Score -> Printf.sprintf "%.3f" (x.value m))
                     (match x.unit_ with
                     | `Ms -> Printf.sprintf "%.1f s" (x.p10 /. 1000.)
                     | `Score -> Printf.sprintf "%g" x.p10)
                     (metric_score m x))
                  ~fix:x.mfix)
            metrics_table
      | None -> ());
      (* Audits that need styles say nothing without them; SEO's do not. An audit two categories
         share (document-title, image-alt) is said once. *)
      let said = Hashtbl.create 8 in
      List.iter
        (fun (a, v) ->
          match v with
          | Fail items when (Styles.available c || a.category = Seo) && not (Hashtbl.mem said a.id)
            ->
              Hashtbl.replace said a.id ();
              let first = List.find_map fst items in
              let shown = List.filteri (fun k _ -> k < 3) items |> List.map snd in
              let more = List.length items - List.length shown in
              Ctx.report c (rule_of a.id) ?el:first
                (Printf.sprintf "Lighthouse's %s audit fails: %s%s." a.id (String.concat "; " shown)
                   (if more > 0 then Printf.sprintf "; and %d more" more else ""))
                ~fix:a.fix
          | _ -> ())
        (Ctx.Fact.get c verdicts))

let checks = [ check ]

(* ── Tests ── *)

let%fixture found s = Probe.found ~styled:true checks s
let%fixture scores_of s = scores (Ctx.make (Probe.page ~styled:true s))

let%fixture clean =
  {|<!doctype html><html lang=en><head><meta charset=utf-8><meta name=viewport content="width=device-width, initial-scale=1"><title>A page</title><meta name=description content="What it is."></head><body><main><h1>Title</h1><p>Text of the page.</p><a href=/more>Read the details</a></main>|}

let%test
    "audits: each failure named under its audit, a clean page at 100 in every category [budget \
     150ms: seventeen pages styled, scored and checked]" =
  let page body =
    {|<!doctype html><html lang=en><head><meta charset=utf-8><title>T</title><meta name=description content=D>|}
    ^ body
  in
  let fails audit body =
    List.exists (fun (r, _) -> r = "lighthouse." ^ audit) (found (page body))
  in
  (* A case that goes the wrong way says which, so a failure names its audit. *)
  let expect want audit body =
    let f = fails audit body in
    if f <> want then
      Printf.eprintf "lighthouse audits: %s %s on %S\n" audit (if f then "fails" else "passes") body;
    f = want
  in
  let s = scores_of clean in
  let said = List.filter (fun (r, _) -> String.starts_with ~prefix:"lighthouse." r) (found clean) in
  let score = function Some n -> string_of_int n | None -> "none" in
  let at_100 =
    s.accessibility = Some 100 && s.best_practices = Some 100 && s.seo = Some 100 && said = []
  in
  if not at_100 then
    Printf.eprintf "lighthouse audits: the clean page scores %s / %s / %s, with %s\n"
      (score s.accessibility) (score s.best_practices) (score s.seo)
      (String.concat ", " (List.map fst said));
  at_100
  && expect true "image-alt"
       {|<meta name=viewport content="width=device-width"></head><main><h1>T</h1><img src=a.png></main>|}
  && expect true "meta-viewport"
       {|<meta name=viewport content="width=device-width, user-scalable=no"></head><main><h1>T</h1></main>|}
  && expect true "label" {|</head><main><h1>T</h1><input type=text></main>|}
  && expect true "aria-required-parent" {|</head><main><h1>T</h1><div role=listitem>x</div></main>|}
  && expect true "aria-valid-attr" {|</head><main><h1>T</h1><div aria-lable=x>x</div></main>|}
  && expect true "heading-order" {|</head><main><h1>T</h1><h3>Skipped</h3></main>|}
  && expect true "skip-link" {|</head><main><h1>T</h1><a href=#gone>Skip</a></main>|}
  && expect true "link-text" {|</head><main><h1>T</h1><a href=/x>click here</a></main>|}
  && expect true "tabindex" {|</head><main><h1>T</h1><button tabindex=3>Go</button></main>|}
  && expect true "list" {|</head><main><h1>T</h1><ul><div>x</div></ul></main>|}
  && expect false "html-lang-valid" {|</head><main><h1>T</h1></main>|}
  && expect false "aria-required-children"
       {|</head><main><h1>T</h1><table role=table><caption>C</caption><tr><td>x</td></tr></table></main>|}
  &&
  let pair gap =
    Printf.sprintf
      {|<meta name=viewport content="width=device-width"><style>button{display:block;width:16px;height:16px;padding:0;border:0;margin-bottom:%dpx}</style></head><main><h1>T</h1><button aria-label=A></button><button aria-label=B></button></main>|}
      gap
  in
  expect true "target-size" (pair 2)
  && expect false "target-size" (pair 40)
  (* A target as wide as the page, held aside from the grid, still crowds a small one beside it. *)
  && expect true "target-size"
       {|<meta name=viewport content="width=device-width"><style>button{display:block;width:16px;height:16px;padding:0;border:0;margin-bottom:2px}a{display:block;height:600px}</style></head><main><h1>T</h1><button aria-label=A></button><a href=/x>Wide</a></main>|}
  (* A slide its carousel clips away is not in the way. *)
  && expect false "target-size"
       {|<meta name=viewport content="width=device-width"><style>button{display:block;width:16px;height:16px;padding:0;border:0;margin-bottom:2px}</style></head><main><h1>T</h1><button aria-label=A></button><div style="height:0;overflow:hidden"><button aria-label=B></button></div></main>|}

let%test "scores: a failing heavy audit lowers its category by its weight" =
  (* image-alt weighs 10 of the applicable accessibility weights. *)
  let s =
    scores_of
      {|<!doctype html><html lang=en><head><meta charset=utf-8><title>T</title></head><body><main><h1>T</h1><img src=a.png></main>|}
  in
  match s.accessibility with Some a -> a < 100 && a > 50 | None -> false
