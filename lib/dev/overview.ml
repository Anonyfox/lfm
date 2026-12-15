open Lfm_base
module D = Lfm_site.Discover
module Verdict = Lfm_agent.Verdict
module State = Lfm_agent.State
module Sessions = Lfm_agent.Sessions

(* ── Findings, by page, for the overlay and /_dev/ ── *)

let finding_json sessions root (d : Diagnostic.t) : Json.t =
  `Assoc
    [
      ("by", `String (Sessions.by sessions d));
      ("rule", `String (Rule_id.to_string d.rule));
      ( "where",
        `String
          (match d.location with
          | Some { file; at } -> (
              let f = if Fs.is_under ~dir:root file then Fs.relative ~base:root file else file in
              match at with Some p -> Printf.sprintf "%s:%d" f p.line | None -> f)
          | None -> "") );
      ("message", `String d.message);
      ("fix", `String d.fix);
    ]

let pages = function D.Standalone p -> [ p ] | D.Site { pages; _ } -> pages

let findings ?page sessions project (v : Verdict.t option) =
  let root = State.root project in
  let pages =
    List.filter
      (fun (p : D.page) -> page = None || page = Some (Preview.url p.path))
      (pages project)
  in
  let all = match v with Some v -> v.findings | None -> [] in
  let is_error (d : Diagnostic.t) = d.severity = Severity.Error in
  let url (p : D.page) = if p.path = "/" then "/" else p.path ^ "/" in
  (* The overview and the socket share the event loop. Resolve each finding's
     page once, in report order, so a browser cannot stall waiting hooks. *)
  let groups = Hashtbl.create 32 in
  let group key = Option.value ~default:[] (Hashtbl.find_opt groups key) in
  List.iter
    (fun d ->
      let add key = Hashtbl.replace groups key (d :: group key) in
      match Sessions.pages sessions d with
      | [] -> add None
      | paths -> List.iter (fun p -> add (Some p)) paths)
    (List.rev all);
  let per =
    List.map
      (fun (p : D.page) ->
        let mine = group (Some p.path) in
        ( url p,
          `Assoc
            [
              ("errors", `List (List.map (finding_json sessions root) (List.filter is_error mine)));
              ( "warnings",
                `List
                  (List.map (finding_json sessions root)
                     (List.filter (fun d -> not (is_error d)) mine)) );
            ] ))
      pages
  in
  let site = group None in
  `Assoc
    [
      ("pages", `Assoc per);
      ( "site",
        `Assoc
          [ ("errors", `List (List.map (finding_json sessions root) (List.filter is_error site))) ]
      );
    ]

(* ── Deliverables: download pages and store packages, found where the compile wrote them ── *)

(* Store packages are written beside the output, never deployed; dev serves them here. *)
let distribution_prefix = "/_dev/distribution/"

(* Previews of deliverables (a spreadsheet's editions as grids), from the project's .lfm/. *)
let preview_prefix = "/_dev/preview/"
let ext f = String.lowercase_ascii (Filename.extension f)

(* Links to every download page (an output folder that holds PDFs or workbooks), every preview and
   every file of the distribution, images shown as thumbnails. Empty when the site sells no
   deliverable. *)
let deliverables ~previews ~output ~distribution =
  let esc s = Lfm_html.Html.escape_text s in
  let by_dir files =
    List.fold_left
      (fun acc f ->
        let d = Filename.dirname f in
        match acc with
        | (d', fs) :: rest when d' = d -> (d, f :: fs) :: rest
        | _ -> (d, [ f ]) :: acc)
      [] (List.sort compare files)
    |> List.rev_map (fun (d, fs) -> (d, List.rev fs))
  in
  let link href name = Printf.sprintf "<a href=\"%s\">%s</a>" (esc href) (esc name) in
  let downloads =
    by_dir (List.filter (fun f -> ext f = ".pdf" || ext f = ".xlsx") output)
    |> List.map (fun (d, pdfs) ->
        let base = if d = "." then "/" else "/" ^ d ^ "/" in
        Printf.sprintf "<li>%s · %s</li>" (link base base)
          (String.concat " · " (List.map (fun f -> link ("/" ^ f) (Filename.basename f)) pdfs)))
  in
  let shipped =
    by_dir distribution
    |> List.map (fun (d, fs) ->
        let images, rest = List.partition (fun f -> List.mem (ext f) [ ".png"; ".jpg" ]) fs in
        Printf.sprintf "<li>%s/%s%s</li>" (esc d)
          (String.concat ""
             (List.map (fun f -> " · " ^ link (distribution_prefix ^ f) (Filename.basename f)) rest))
          (match images with
          | [] -> ""
          | _ ->
              "<div class=shots>"
              ^ String.concat ""
                  (List.map
                     (fun f ->
                       let u = esc (distribution_prefix ^ f) in
                       Printf.sprintf "<a href=\"%s\"><img src=\"%s\" alt=\"%s\" loading=lazy></a>"
                         u u
                         (esc (Filename.basename f)))
                     images)
              ^ "</div>"))
  in
  let shown =
    by_dir (List.filter (fun f -> ext f = ".html") previews)
    |> List.map (fun (d, fs) ->
        Printf.sprintf "<li>%s%s</li>" (esc d)
          (String.concat ""
             (List.map
                (fun f ->
                  " · "
                  ^ link (preview_prefix ^ f) (Filename.remove_extension (Filename.basename f)))
                fs)))
  in
  let section title = function
    | [] -> ""
    | items -> Printf.sprintf "<h2>%s</h2><ul>%s</ul>" title (String.concat "" items)
  in
  section "Download pages" downloads ^ section "Previews" shown ^ section "Store packages" shipped

(* ── /_dev/: every page with its findings, Lighthouse scores and intensity ── *)

(* One page's row. A score is coloured as Lighthouse colours it: below 50 red, below 90 amber. *)
let page_row ~url ~errors ~warnings (s : Verdict.score option) =
  let esc s = Lfm_html.Html.escape_text s in
  let count n cls = Printf.sprintf "<td class=%s>%d</td>" (if n > 0 then cls else "z") n in
  let score = function
    | Some n ->
        Printf.sprintf "<td%s>%d</td>"
          (if n < 50 then " class=e" else if n < 90 then " class=w" else "")
          n
    | None -> "<td class=z>–</td>"
  in
  let cells =
    match s with
    | Some s ->
        score s.performance ^ score s.accessibility ^ score s.best_practices ^ score s.seo
        ^ Printf.sprintf "<td>%s</td>" (Lfm_base.Intensity.to_string s.intensity)
    | None -> String.concat "" (List.init 5 (fun _ -> "<td class=z>–</td>"))
  in
  Printf.sprintf "<tr><td><a href=\"%s\">%s</a></td>%s%s%s</tr>" (esc url) (esc url)
    (count errors "e") (count warnings "w") cells

let activity sessions root verdict =
  let esc = Lfm_html.Html.escape_text in
  let row (d : Diagnostic.t) =
    let id = Rule_id.to_string d.rule in
    Printf.sprintf "<li><a href='/_dev/rules/%s'>%s</a> %s · %s · %s<br>%s</li>" id id
      (esc (Lfm_agent.Feedback.where root d))
      (esc (Sessions.by sessions d))
      (esc d.message) (esc d.fix)
  in
  let group title items =
    Printf.sprintf "<details><summary>%s · %d findings</summary><ul>%s</ul></details>" title
      (List.length items)
      (String.concat "" (List.map row items))
  in
  let agent (name, files, owned) =
    "<h3>" ^ esc name ^ "</h3><p>"
    ^ String.concat " · " (List.map esc files)
    ^ "</p>" ^ group "Owned" owned
  in
  let people = Sessions.people sessions in
  (if people = [] then "" else "<h2>Sessions</h2>" ^ String.concat "" (List.map agent people))
  ^
  match verdict with
  | None -> ""
  | Some (v : Verdict.t) -> "<h2>Findings</h2>" ^ group "Site" v.findings

let overview ~products ~links sessions project (v : Verdict.t option) ~compiling =
  let pages = pages project in
  let f = findings sessions project v in
  let count url k =
    match f with
    | `Assoc [ ("pages", `Assoc per); _ ] -> (
        match List.assoc_opt url per with
        | Some (`Assoc l) -> (
            match List.assoc_opt k l with Some (`List x) -> List.length x | _ -> 0)
        | _ -> 0)
    | _ -> 0
  in
  let esc s = Lfm_html.Html.escape_text s in
  let scores = match v with Some v -> v.scores | None -> [] in
  let rows =
    String.concat ""
      (List.map
         (fun (p : D.page) ->
           let url = if p.path = "/" then "/" else p.path ^ "/" in
           page_row ~url ~errors:(count url "errors") ~warnings:(count url "warnings")
             (List.find_opt (fun (s : Verdict.score) -> s.path = p.path) scores))
         pages)
  in
  let products =
    match products with
    | [] -> ""
    | items ->
        let product (d : Lfm_compile.Build.deliverable) =
          let url = Preview.url d.page in
          let name = Printf.sprintf "%s · %s · %s" d.name (Lfm_deliver.Kind.name d.kind) d.page in
          let title = Printf.sprintf "<a href='%s'>%s</a>" (Http.encode url) (esc name) in
          let errors = count url "errors" and warnings = count url "warnings" in
          Printf.sprintf "<li>%s · %s · %s</li>" title (Human.plural errors "error")
            (Human.plural warnings "warning")
        in
        "<h2>Deliverables by page</h2><ul>" ^ String.concat "" (List.map product items) ^ "</ul>"
  in
  let status =
    match v with
    | None -> "not compiled yet"
    | Some v ->
        Printf.sprintf "%d pages · %d errors · %d warnings · compiled in %.0f ms%s" v.pages
          (Verdict.errors v) (Verdict.warnings v) v.ms
          (if compiling then " · compiling…" else "")
  in
  Printf.sprintf
    {|<!doctype html><html lang=en><meta charset=utf-8><meta name=viewport content="width=device-width, initial-scale=1"><title>lfm dev</title><style>:root{color-scheme:light;background:#fff}body{font:15px/1.5 system-ui,sans-serif;max-width:860px;margin:40px auto;padding:0 16px;color:#18181b}table{border-collapse:collapse;width:100%%}td,th{padding:6px 10px;border-bottom:1px solid #e4e4e7;text-align:left}td.e{color:#b91c1c;font-weight:600}td.w{color:#a16207}td.z{color:#a1a1aa}h2{font-size:17px;margin-top:32px}li{margin:6px 0}.shots{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:8px;margin-top:8px}.shots img{width:100%%;display:block;border:1px solid #e4e4e7}.t{overflow-x:auto}</style><h1>lfm dev</h1><p>%s · <a href="/_dev/frames/">Frames</a></p><div class=t><table><tr><th>Page</th><th>Errors</th><th>Warnings</th><th>Performance</th><th>Accessibility</th><th>Best practices</th><th>SEO</th><th>Intensity</th></tr>%s</table></div>%s%s|}
    (esc status) rows
    (let output, distribution, previews = links in
     products
     ^ deliverables ~previews ~output ~distribution
     ^ activity sessions (State.root project) v)
    Client.script

let%test "the deliverables: each download page with its PDFs, each store package with its images" =
  let html =
    deliverables
      ~output:[ "k7m2/index.html"; "k7m2/plan-a4.pdf"; "index.html"; "s9q4/budget-en.xlsx" ]
      ~distribution:
        [
          "plan/printable/plan-a4.pdf";
          "plan/printable/listing-01.png";
          "plan/printable/stores/etsy.md";
        ]
      ~previews:[ "plan/spreadsheet/en.html" ]
  in
  let has s = Text.contains html s in
  has {|<a href="/k7m2/">/k7m2/</a> · <a href="/k7m2/plan-a4.pdf">plan-a4.pdf</a>|}
  && has {|<a href="/_dev/distribution/plan/printable/plan-a4.pdf">|}
  && has {|<img src="/_dev/distribution/plan/printable/listing-01.png"|}
  && has {|<a href="/_dev/distribution/plan/printable/stores/etsy.md">etsy.md</a>|}
  && has {|<a href="/s9q4/">/s9q4/</a> · <a href="/s9q4/budget-en.xlsx">budget-en.xlsx</a>|}
  && has {|<a href="/_dev/preview/plan/spreadsheet/en.html">en</a>|}
  && deliverables ~output:[] ~distribution:[] ~previews:[] = ""

let%test
    "a page's row: its counts, the four Lighthouse scores coloured as Lighthouse does, its \
     intensity" =
  let s =
    {
      Verdict.path = "/pricing";
      intensity = Lfm_base.Intensity.Balanced;
      performance = Some 97;
      accessibility = Some 72;
      best_practices = Some 40;
      seo = None;
    }
  in
  page_row ~url:"/pricing/" ~errors:1 ~warnings:0 (Some s)
  = {|<tr><td><a href="/pricing/">/pricing/</a></td><td class=e>1</td><td class=z>0</td><td>97</td><td class=w>72</td><td class=e>40</td><td class=z>–</td><td>balanced</td></tr>|}
  && Text.contains
       (page_row ~url:"/" ~errors:0 ~warnings:2 None)
       {|<td class=w>2</td><td class=z>–</td>|}
