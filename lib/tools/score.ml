(* lfm tools score (rewrite/tools.md): Lighthouse's four scores without Chrome, for one page, a
   folder or a sitemap; a gate with --min, Lighthouse's own report JSON with --lhr. *)
open Lfm_base
module L = Lfm_check.Lighthouse
module F = Lfm_compile.Foreign

type category = Performance | Accessibility | Best_practices | Seo

let categories = [ Performance; Accessibility; Best_practices; Seo ]

let category_name = function
  | Performance -> "performance"
  | Accessibility -> "accessibility"
  | Best_practices -> "best practices"
  | Seo -> "seo"

let category_id = function
  | Performance -> "performance"
  | Accessibility -> "accessibility"
  | Best_practices -> "best-practices"
  | Seo -> "seo"

let category_title = function
  | Performance -> "Performance"
  | Accessibility -> "Accessibility"
  | Best_practices -> "Best Practices"
  | Seo -> "SEO"

(* The names --min reads: Lighthouse's ids, ours, and their short forms. *)
let category_of_name n =
  match String.lowercase_ascii (String.trim n) with
  | "performance" | "perf" -> Some Performance
  | "accessibility" | "a11y" -> Some Accessibility
  | "best-practices" | "best_practices" | "bestpractices" | "bp" -> Some Best_practices
  | "seo" -> Some Seo
  | _ -> None

let value (s : L.scores) = function
  | Performance -> s.performance
  | Accessibility -> s.accessibility
  | Best_practices -> s.best_practices
  | Seo -> s.seo

(* "90" for all four, or "performance=95,seo=100". *)
let parse_min spec =
  let num v =
    match int_of_string_opt (String.trim v) with
    | Some n when n >= 0 && n <= 100 -> Ok n
    | _ -> Error (Printf.sprintf "%s is not a score from 0 to 100." (Text.quote v))
  in
  match String.index_opt spec '=' with
  | None -> Result.map (fun n -> List.map (fun c -> (c, n)) categories) (num spec)
  | Some _ ->
      List.fold_left
        (fun acc part ->
          match acc with
          | Error _ -> acc
          | Ok l -> (
              match String.split_on_char '=' part with
              | [ k; v ] -> (
                  match (category_of_name k, num v) with
                  | Some c, Ok n -> Ok (l @ [ (c, n) ])
                  | None, _ ->
                      Error
                        (Printf.sprintf
                           "%s is not a category: use performance, accessibility, best-practices \
                            or seo."
                           (Text.quote k))
                  | _, Error e -> Error e)
              | _ -> Error (Printf.sprintf "%s is not category=score." (Text.quote part))))
        (Ok [])
        (List.filter (fun p -> String.trim p <> "") (String.split_on_char ',' spec))

(* ── Formats ── *)

let seconds ms =
  if ms >= 1000. then Printf.sprintf "%.1f s" (ms /. 1000.) else Printf.sprintf "%.0f ms" ms

(* A shift score as Lighthouse shows it: three places at most, trailing zeros dropped. *)
let shift v =
  let s = Printf.sprintf "%.3f" v in
  let n = ref (String.length s) in
  while !n > 0 && s.[!n - 1] = '0' do
    decr n
  done;
  if !n > 0 && s.[!n - 1] = '.' then decr n;
  String.sub s 0 !n

let shown (m : L.metric_result) = if m.milliseconds then seconds m.measured else shift m.measured
let score_text = function Some n -> string_of_int n | None -> "–"

let scores_line (s : L.scores) =
  String.concat " · "
    (List.map (fun c -> category_name c ^ " " ^ score_text (value s c)) categories)

let metrics_line (s : L.scores) =
  match s.metrics with
  | None -> "metrics could not be simulated"
  | Some m ->
      String.concat " · "
        (List.map (fun (r : L.metric_result) -> r.short ^ " " ^ shown r) (L.metric_results m))

(* The lowest of a page's scores: what sorts pages, worst first. *)
let lowest (s : L.scores) =
  List.fold_left (fun m c -> min m (Option.value ~default:(-1) (value s c))) 101 categories

(* ── Lighthouse's report JSON ── *)

let iso_time t =
  let tm = Unix.gmtime t in
  Printf.sprintf "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ" (tm.tm_year + 1900) (tm.tm_mon + 1)
    tm.tm_mday tm.tm_hour tm.tm_min tm.tm_sec
    (int_of_float ((t -. Float.of_int (int_of_float t)) *. 1000.))

let num f = `Float (Float.round (f *. 1000.) /. 1000.)

let lhr ~version ~fetch_time ~url (s : L.scores) : Json.t =
  let metrics = match s.metrics with Some m -> L.metric_results m | None -> [] in
  let metric_audit (r : L.metric_result) =
    ( r.metric,
      `Assoc
        [
          ("id", `String r.metric);
          ("title", `String r.mtitle);
          ( "description",
            `String "Simulated by lfm from what the page loads, as Lighthouse's Lantern." );
          ("score", num r.mscore);
          ("scoreDisplayMode", `String "numeric");
          ("numericValue", num r.measured);
          ("numericUnit", `String (if r.milliseconds then "millisecond" else "unitless"));
          ("displayValue", `String (shown r));
        ] )
  in
  let audit (a : L.audit_result) =
    let score, mode =
      match a.outcome with
      | Passed -> (`Int 1, "binary")
      | Failed _ -> (`Int 0, "binary")
      | Not_applicable -> (`Null, "notApplicable")
    in
    ( a.audit,
      `Assoc
        ([
           ("id", `String a.audit);
           ("title", `String a.atitle);
           ("description", `String a.afix);
           ("score", score);
           ("scoreDisplayMode", `String mode);
         ]
        @
        match a.outcome with
        | Failed items ->
            [
              ( "details",
                `Assoc
                  [
                    ("type", `String "table");
                    ( "headings",
                      `List
                        [
                          `Assoc
                            [
                              ("key", `String "node");
                              ("valueType", `String "text");
                              ("label", `String "Failing elements");
                            ];
                        ] );
                    ("items", `List (List.map (fun i -> `Assoc [ ("node", `String i) ]) items));
                  ] );
            ]
        | _ -> []) )
  in
  let group g = List.filter (fun (a : L.audit_result) -> a.group = g) s.audits in
  let category c refs =
    ( category_id c,
      `Assoc
        [
          ("id", `String (category_id c));
          ("title", `String (category_title c));
          ("score", match value s c with Some n -> num (Float.of_int n /. 100.) | None -> `Null);
          ("auditRefs", `List refs);
        ] )
  in
  let refs l = List.map (fun (id, w) -> `Assoc [ ("id", `String id); ("weight", num w) ]) l in
  `Assoc
    [
      ("lighthouseVersion", `String "13.7.0");
      ("requestedUrl", `String url);
      ("mainDocumentUrl", `String url);
      ("finalUrl", `String url);
      ("finalDisplayedUrl", `String url);
      ("fetchTime", `String (iso_time fetch_time));
      ("gatherMode", `String "navigation");
      ("runWarnings", `List []);
      ("userAgent", `String ("lfm/" ^ version));
      ( "environment",
        `Assoc
          [
            ("networkUserAgent", `String ("lfm/" ^ version));
            ("hostUserAgent", `String ("lfm/" ^ version));
            ("benchmarkIndex", `Int 0);
            ("credits", `Assoc []);
          ] );
      ( "configSettings",
        `Assoc
          [
            ("formFactor", `String "mobile");
            ("throttlingMethod", `String "simulate");
            ( "throttling",
              `Assoc
                [
                  ("rttMs", `Int 150);
                  ("throughputKbps", `Float 1638.4);
                  ("requestLatencyMs", `Float 562.5);
                  ("downloadThroughputKbps", `Float 1474.56);
                  ("uploadThroughputKbps", `Int 675);
                  ("cpuSlowdownMultiplier", `Int 4);
                ] );
            ( "screenEmulation",
              `Assoc
                [
                  ("mobile", `Bool true);
                  ("width", `Int 412);
                  ("height", `Int 823);
                  ("deviceScaleFactor", `Float 1.75);
                  ("disabled", `Bool false);
                ] );
            ("locale", `String "en-US");
          ] );
      ("audits", `Assoc (List.map metric_audit metrics @ List.map audit s.audits));
      ( "categories",
        `Assoc
          [
            category Performance
              (refs (List.map (fun (r : L.metric_result) -> (r.metric, r.share)) metrics));
            category Accessibility
              (refs
                 (List.map
                    (fun (a : L.audit_result) -> (a.audit, a.aweight))
                    (group `Accessibility)));
            category Best_practices
              (refs
                 (List.map
                    (fun (a : L.audit_result) -> (a.audit, a.aweight))
                    (group `Best_practices)));
            category Seo
              (refs (List.map (fun (a : L.audit_result) -> (a.audit, a.aweight)) (group `Seo)));
          ] );
      ("categoryGroups", `Assoc []);
      ("timing", `Assoc [ ("total", `Int 0) ]);
      ("i18n", `Assoc [ ("rendererFormattedStrings", `Assoc []) ]);
      ( "lfm",
        `Assoc
          [
            ("version", `String version);
            ( "note",
              `String
                "Scored by lfm without a browser: Lighthouse 13.7's audits, weights and curves; \
                 the metrics simulated with Lighthouse's Lantern from what the page loads." );
          ] );
    ]

(* What holds a category back, for the fix of a score below --min: the weakest metrics, or the
   failing audits. *)
let why (s : L.scores) c =
  match c with
  | Performance -> (
      match s.metrics with
      | None -> "Its metrics could not be simulated; the build.engine finding above says why."
      | Some m -> (
          let weak =
            List.filter (fun (r : L.metric_result) -> r.mscore < 0.995) (L.metric_results m)
            |> List.sort (fun (a : L.metric_result) b ->
                compare ((1. -. b.mscore) *. b.share) ((1. -. a.mscore) *. a.share))
            |> List.filteri (fun k _ -> k < 2)
          in
          match weak with
          | [] -> "Every metric scores fully; the score is rounding."
          | first :: _ as l ->
              "It loses most on "
              ^ String.concat " and "
                  (List.map
                     (fun (r : L.metric_result) ->
                       Printf.sprintf "%s %s (%.0f of %.0f points)" r.short (shown r)
                         (r.mscore *. r.share) r.share)
                     l)
              ^ ". " ^ first.advice))
  | _ -> (
      let g =
        match c with
        | Accessibility -> `Accessibility
        | Best_practices -> `Best_practices
        | _ -> `Seo
      in
      match
        List.filter_map
          (fun (a : L.audit_result) ->
            match a.outcome with Failed _ when a.group = g -> Some a.audit | _ -> None)
          s.audits
      with
      | [] -> "No audit of it fails; it could not be scored without the page's styles."
      | ids -> "Fix its failing audits above: " ^ String.concat ", " ids ^ ".")

(* ── The tool ── *)

(* A page's URL: as fetched or served; a local page's file:// URL, never lfm's placeholder. *)
let local (p : F.page) = Text.contains p.served "://lfm.invalid/"

let url_of ?(input = "") (p : F.page) =
  if Input.is_url p.file then p.file
  else if not (local p) then p.served
  else if input = "-" || input = "" then "stdin"
  else
    let path =
      if Sys.file_exists input && Sys.is_directory input then Filename.concat input p.file
      else input
    in
    "file://" ^ Fs.absolute path

(* How the report names a page: a URL as fetched, a local page by its path as given. *)
let name_of input (p : F.page) =
  if Input.is_url p.file || Input.is_url input then url_of p
  else if input = "-" then "stdin"
  else if Sys.file_exists input && Sys.is_directory input then
    (* A page of a folder by the path it is served at: /sommerfest/. *)
    match Href.parse p.served with
    | Ok h -> h.path
    | Error _ -> p.file
  else Human.relative ~root:(Sys.getcwd ()) input

let run ~par ~version ?origin ?base ?(min = []) ?(lhr_out = false) ?out input =
  let t0 = Unix.gettimeofday () in
  match Input.pages ?origin ?base input with
  | Error ds ->
      Tool.failed ~pipes:lhr_out "tools score" ds
        ~next:"give lfm tools score a page, a folder, a URL or -"
  | Ok (site, notes) ->
      let found, scores = F.check_scored ~par site in
      let pages =
        List.combine site.pages
          (List.map (fun (r : Lfm_check.Site.page) -> (r.name, r.scores)) scores)
      in
      (* The audits that fail, and what kept a page from being scored. *)
      let findings =
        List.filter
          (fun (d : Diagnostic.t) ->
            let id = Rule_id.to_string d.rule in
            String.starts_with ~prefix:"lighthouse." id || id = "build.engine")
          found
      in
      let below =
        List.concat_map
          (fun ((p : F.page), (_, s)) ->
            List.filter_map
              (fun (c, n) ->
                match value s c with
                | Some v when v >= n -> None
                | v ->
                    Some
                      (Rule.report Tool_rules.score
                         (match v with
                         | Some v ->
                             Printf.sprintf "%s scores %s %d, below --min %d." (name_of input p)
                               (category_name c) v n
                         | None ->
                             Printf.sprintf
                               "%s could not be scored for %s, so it cannot meet --min %d."
                               (name_of input p) (category_name c) n)
                         ~fix:(why s c)))
              min)
          pages
      in
      let sorted =
        List.stable_sort (fun (_, (_, a)) (_, (_, b)) -> compare (lowest a) (lowest b)) pages
      in
      let body =
        (match sorted with
          | [ (_, (_, s)) ] -> [ scores_line s; metrics_line s ]
          | _ ->
              (* The pages below 100, worst first, at most ten; the rest counted. *)
              let short = List.filter (fun (_, (_, s)) -> lowest s < 100) sorted in
              let shown = List.filteri (fun k _ -> k < 10) short in
              let full = List.length sorted - List.length short in
              let lowest_line =
                List.filter_map
                  (fun c ->
                    match
                      List.fold_left
                        (fun acc ((p : F.page), (_, s)) ->
                          match (value s c, acc) with
                          | Some v, Some (m, _) when v >= m -> acc
                          | Some v, _ -> Some (v, name_of input p)
                          | None, _ -> acc)
                        None pages
                    with
                    | Some (v, u) when v < 100 ->
                        Some (Printf.sprintf "%s %d %s" (category_name c) v u)
                    | Some _ -> None
                    | None -> Some (category_name c ^ " could not be scored"))
                  categories
              in
              (if shown = [] then []
               else
                 Printf.sprintf "%5s %5s %5s %5s   %s" "perf" "a11y" "bp" "seo" "page"
                 :: List.map
                      (fun ((p : F.page), (_, s)) ->
                        Printf.sprintf "%5s %5s %5s %5s   %s" (score_text s.L.performance)
                          (score_text s.accessibility) (score_text s.best_practices)
                          (score_text s.seo) (name_of input p))
                      shown)
              @ (if List.length short > 10 then
                   [ Printf.sprintf "%d more pages below 100" (List.length short - 10) ]
                 else [])
              @ (if full = List.length sorted then
                   [ Printf.sprintf "every page scores 100 in every category" ]
                 else if full > 0 then
                   [
                     Printf.sprintf "%d %s 100 in every category" full
                       (if full = 1 then "page scores" else "pages score");
                   ]
                 else [])
              @ if lowest_line = [] then [] else [ "lowest  " ^ String.concat " · " lowest_line ])
        @ notes
      in
      let fetch_time = Unix.gettimeofday () in
      let reports =
        List.map
          (fun ((p : F.page), (_, s)) ->
            (url_of ~input p, lhr ~version ~fetch_time ~url:(url_of ~input p) s))
          pages
      in
      let payload, write_error =
        if not lhr_out then (Tool.Nothing, [])
        else
          match (reports, out) with
          | [ (_, j) ], (None | Some "-") -> (Tool.Text (Json.to_string j ^ "\n"), [])
          | [ (_, j) ], Some f
            when (not (Sys.file_exists f && Sys.is_directory f))
                 && not (String.ends_with ~suffix:"/" f) ->
              (Tool.Files [ (f, Json.to_string j ^ "\n") ], [])
          | _, Some dir when dir <> "-" ->
              (* Lighthouse CI's own names, so lhci upload reads the folder as it is. *)
              let stamp = Printf.sprintf "%.0f" (fetch_time *. 1000.) in
              ( Tool.Files
                  (List.mapi
                     (fun k (_, j) ->
                       ( Filename.concat dir (Printf.sprintf "lhr-%s-%d.json" stamp (k + 1)),
                         Json.to_string j ^ "\n" ))
                     reports),
                [] )
          | _ ->
              ( Tool.Nothing,
                [
                  Rule.report Tool_rules.output
                    (Printf.sprintf "--lhr makes one report per page, and %d pages were scored."
                       (List.length reports))
                    ~fix:"Add -o .lighthouseci/ to write them where lhci upload reads them.";
                ] )
      in
      let findings = findings @ below @ write_error in
      let n = List.length pages in
      let headline =
        Printf.sprintf "scored %s in %.0f ms"
          (if n = 1 then name_of input (fst (List.hd pages))
           else Printf.sprintf "%d pages of %s" n (Human.relative ~root:(Sys.getcwd ()) input))
          ((Unix.gettimeofday () -. t0) *. 1000.)
      in
      let all_full = List.for_all (fun (_, (_, s)) -> lowest s = 100) pages in
      let next =
        if below <> [] then "raise each score below --min as its fix says, and score again"
        else if write_error <> [] then "add -o .lighthouseci/ and score again"
        else if all_full then "nothing to improve"
        else if findings = [] then "nothing to fix: every audit passes"
        else "fix the failing audits above, lowest category first"
      in
      let data =
        [
          ( "pages",
            `List
              (List.map
                 (fun ((p : F.page), (_, (s : L.scores))) ->
                   `Assoc
                     ([
                        ("page", `String (name_of input p));
                        ("url", if local p then `Null else `String (url_of p));
                        ("performance", match s.performance with Some v -> `Int v | None -> `Null);
                        ( "accessibility",
                          match s.accessibility with Some v -> `Int v | None -> `Null );
                        ( "bestPractices",
                          match s.best_practices with Some v -> `Int v | None -> `Null );
                        ("seo", match s.seo with Some v -> `Int v | None -> `Null);
                      ]
                     @
                     match s.metrics with
                     | Some m ->
                         [
                           ( "metrics",
                             `Assoc
                               (List.map
                                  (fun (r : L.metric_result) ->
                                    ( String.lowercase_ascii r.short,
                                      if r.milliseconds then
                                        `Int (Float.to_int (Float.round r.measured))
                                      else num r.measured ))
                                  (L.metric_results m)) );
                         ]
                     | None -> []))
                 pages) );
        ]
        @ if notes = [] then [] else [ ("notes", `List (List.map (fun s -> `String s) notes)) ]
      in
      Tool.make ~pipes:lhr_out ~body ~payload
        (Report.make "tools score" ~headline ~findings ~data ~next)

(* ── Tests ── *)

let%test "--min: one score for all, or per category by any of its names; mistakes say why" =
  parse_min "90" = Ok [ (Performance, 90); (Accessibility, 90); (Best_practices, 90); (Seo, 90) ]
  && parse_min "perf=95, bp=80,a11y=100"
     = Ok [ (Performance, 95); (Best_practices, 80); (Accessibility, 100) ]
  && (match parse_min "speed=3" with Error e -> Text.contains e "not a category" | Ok _ -> false)
  && (match parse_min "120" with Error e -> Text.contains e "0 to 100" | Ok _ -> false)
  && match parse_min "seo" with Error _ -> true | Ok _ -> false

let%test "a shift score as Lighthouse shows it" =
  shift 0. = "0" && shift 0.03 = "0.03" && shift 0.0274 = "0.027" && shift 1. = "1"

let%test
    "Lighthouse's report: its version, the four categories with weights, every audit [budget \
     300ms: one page styled and scored]" =
  Lfm_testkit.with_temp_dir "lfm-tools-score" (fun dir ->
      let page = Filename.concat dir "index.html" in
      Out_channel.with_open_bin page (fun oc ->
          output_string oc
            "<!doctype html><html lang=en><head><meta charset=utf-8><meta name=viewport \
             content=\"width=device-width\"><title>T</title><meta name=description \
             content=D></head><body><main><h1>T</h1><img src=a.png></main>");
      let t = run ~par:Lfm_par.sequential ~version:"0.0.0" ~lhr_out:true page in
      match t.payload with
      | Tool.Text j -> (
          match Json.of_string j with
          | Ok (`Assoc l) -> (
              let get k = List.assoc_opt k l in
              let cat k =
                match get "categories" with
                | Some (`Assoc cs) -> (
                    match List.assoc_opt k cs with Some (`Assoc c) -> c | _ -> [])
                | _ -> []
              in
              get "lighthouseVersion" = Some (`String "13.7.0")
              && List.for_all
                   (fun k -> cat k <> [])
                   [ "performance"; "accessibility"; "best-practices"; "seo" ]
              && (match List.assoc_opt "score" (cat "accessibility") with
                | Some (`Float f) -> f > 0. && f < 1.
                | _ -> false)
              && (match get "audits" with
                | Some (`Assoc a) -> (
                    match List.assoc_opt "image-alt" a with
                    | Some (`Assoc x) -> List.assoc_opt "score" x = Some (`Int 0)
                    | _ -> false)
                | _ -> false)
              &&
              match get "finalDisplayedUrl" with
              | Some (`String u) -> String.starts_with ~prefix:"file://" u
              | _ -> false)
          | _ -> false)
      | _ -> false)
