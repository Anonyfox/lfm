open! Lfm_compile

let%test
    "a page's printable renders in the build, a site component included and used; its findings are \
     the build's [budget 400ms: a compile]" =
  Lfm_testkit.with_temp_dir "lfm-printable" @@ fun root ->
  let write rel s =
    Lfm_base.Fs.mkdir_p (Filename.dirname (Filename.concat root rel));
    Lfm_base.Fs.write_atomic (Filename.concat root rel) s
  in
  write "lfm-root.json"
    {|{"url":"https://t.test","language":"de","description":"A test page.","seller":{"name":"Fox"}}|};
  write "_shared/tab/tab.html" {|<b class="tab">{{ label }}</b>|};
  write "a/lfm.json" {|{"title":"Mappe"}|};
  write "a/page.html"
    {|<!doctype html><html lang="de"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1></main></body></html>|};
  write "a/deliverables/printable/printable.html"
    {|<section>{{ tab(label=printable.seller) }}<a class="page-ref" href="#nope"></a></section>|};
  match Lfm_site.Discover.discover Project.fs root with
  | Ok p ->
      let r = Build.compile p in
      List.length r.deliverables = 1
      && (not
            (List.exists
               (fun (d : Lfm_base.Diagnostic.t) ->
                 Lfm_base.Rule_id.to_string d.rule = "template.unused")
               r.findings))
      && List.exists
           (fun (d : Lfm_base.Diagnostic.t) ->
             Lfm_base.Rule_id.to_string d.rule = "printable.refs"
             && d.message = "Nothing has the id \"nope\"."
             &&
             match d.location with
             | Some l -> Filename.basename l.file = "printable.html"
             | None -> false)
           r.findings
  | Error _ -> false

let%test
    "a printable sold on its page ships its PDFs and download page at its path; no settings, or a \
     page naming it, is an error [budget 1000ms: three compiles, two printed]" =
  Lfm_testkit.with_temp_dir "lfm-sell" @@ fun root ->
  let write rel s =
    Lfm_base.Fs.mkdir_p (Filename.dirname (Filename.concat root rel));
    Lfm_base.Fs.write_atomic (Filename.concat root rel) s
  in
  let page body =
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1>|}
    ^ body ^ {|</main></body></html>|}
  in
  write "lfm-root.json" {|{"url":"https://t.test","language":"en","description":"A test page."}|};
  write "plan/page.html" (page "");
  write "plan/deliverables/printable/printable.html"
    "<section><h1>Plan</h1><p>Write here.</p></section>";
  let run cfg =
    write "plan/lfm.json" cfg;
    match Lfm_site.Discover.discover Project.fs root with
    | Ok p ->
        let r = Build.compile p in
        ( List.map (fun (d : Lfm_base.Diagnostic.t) -> Lfm_base.Rule_id.to_string d.rule) r.findings,
          List.map (fun (o : Output.t) -> o.path) r.outputs )
    | Error _ -> ([ "discover" ], [])
  in
  let no_path, _ = run {|{"title":"Plan"}|} in
  let ok, outputs =
    run {|{"title":"Plan","deliverables":{"printable":{"path":"q7m2xk9vbp4tw8rn"}}}|}
  in
  write "plan/page.html" (page {|<a href="/q7m2xk9vbp4tw8rn/">free</a>|});
  let leak, _ = run {|{"title":"Plan","deliverables":{"printable":{"path":"q7m2xk9vbp4tw8rn"}}}|} in
  List.mem "printable.config" no_path
  && (not (List.mem "deliver.path" ok))
  && List.mem "q7m2xk9vbp4tw8rn/index.html" outputs
  && List.mem "q7m2xk9vbp4tw8rn/plan-a4.pdf" outputs
  && List.mem "deliver.leak" leak

let%test
    "a spreadsheet sold on its page ships its .xlsx files and download page at its path; no \
     config, or a page naming the path, is an error [budget 1500ms: three compiles, eight \
     workbooks written and verified]" =
  Lfm_testkit.with_temp_dir "lfm-sheet" @@ fun root ->
  let write rel s =
    Lfm_base.Fs.mkdir_p (Filename.dirname (Filename.concat root rel));
    Lfm_base.Fs.write_atomic (Filename.concat root rel) s
  in
  let page body =
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1>|}
    ^ body ^ {|</main></body></html>|}
  in
  write "lfm-root.json" {|{"url":"https://t.test","language":"en","description":"A test page."}|};
  write "budget/page.html" (page "");
  write "budget/deliverables/spreadsheet/workbook.json"
    {|{"editions":[{"key":"en","language":"en","currency":"USD"}],"today":"2026-10-19","sheets":[
{"key":"data","name":"Data","kind":"table","rows":3,"columns":[{"key":"n","title":"N","type":"number"},{"key":"t","title":"T","type":"number","formula":"=[.n]*2"}],"seed":[{"n":1}]},
{"key":"calc","name":"Calc","kind":"report","cells":[{"at":"B2","formula":"=SUM([data.n])","name":"total"}]}],
"datasets":{"example":{"tables":{"data":[{"n":4}]}}},"expect":{"empty":{"total":1},"example":{"total":4}}}|};
  let run cfg =
    write "budget/lfm.json" cfg;
    match Lfm_site.Discover.discover Project.fs root with
    | Ok p ->
        let r = Build.compile p in
        ( List.map (fun (d : Lfm_base.Diagnostic.t) -> Lfm_base.Rule_id.to_string d.rule) r.findings,
          List.map (fun (o : Output.t) -> o.path) r.outputs,
          r.deliverables )
    | Error _ -> ([ "discover" ], [], [])
  in
  let none, _, _ = run {|{"title":"Budget"}|} in
  let cfg = {|{"title":"Budget","deliverables":{"spreadsheet":{"path":"q7m2xk9vbp4tw8rn"}}}|} in
  let ok, outputs, deliverables = run cfg in
  write "budget/page.html" (page {|<a href="/q7m2xk9vbp4tw8rn/">free</a>|});
  let leak, _, _ = run cfg in
  List.mem "spreadsheet.config" none
  && (not
        (List.exists
           (fun r ->
             List.mem r
               [
                 "spreadsheet.config";
                 "spreadsheet.package";
                 "spreadsheet.compat";
                 "spreadsheet.formulas";
                 "spreadsheet.workbook";
                 "config.unknown-key";
               ])
           ok))
  && List.mem "q7m2xk9vbp4tw8rn/index.html" outputs
  && List.mem "q7m2xk9vbp4tw8rn/spreadsheet-en.xlsx" outputs
  && List.mem "q7m2xk9vbp4tw8rn/spreadsheet-en-example.xlsx" outputs
  && List.exists (fun (d : Build.deliverable) -> d.kind = Lfm_deliver.Kind.Spreadsheet) deliverables
  && List.mem "deliver.leak" leak

let%test
    "testdata/budget compiles to everything a buyer and a shop see: on its page the files, start \
     guides and download page; in shops a package per language with its images and guides; \
     previews for lfm dev either way [budget 6000ms: two compiles, eight workbooks, four start \
     guides and seven listing images]" =
  Lfm_testkit.with_temp_dir "lfm-sheet-out" @@ fun root ->
  let write rel s =
    Lfm_base.Fs.mkdir_p (Filename.dirname (Filename.concat root rel));
    Lfm_base.Fs.write_atomic (Filename.concat root rel) s
  in
  write "lfm-root.json"
    {|{"url":"https://t.test","language":"en","description":"A test page.","seller":{"name":"Fox & Co"}}|};
  write "budget/page.html"
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1></main></body></html>|};
  List.iter
    (fun f ->
      match Lfm_base.Fs.read (Filename.concat "../../spreadsheet/testdata/budget" f) with
      | Some s -> write ("budget/deliverables/spreadsheet/" ^ f) s
      | None -> failwith f)
    [ "workbook.json"; "concept.md"; "listing.md"; "listing.de.md" ];
  let sheets =
    {|"sheets":{"en":"https://docs.google.com/spreadsheets/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/edit","en-example":"https://docs.google.com/spreadsheets/d/2AbCdEfGhIjKlMnOpQrStUvWxYz/edit","de":"https://docs.google.com/spreadsheets/d/3AbCdEfGhIjKlMnOpQrStUvWxYz/edit","de-example":"https://docs.google.com/spreadsheets/d/4AbCdEfGhIjKlMnOpQrStUvWxYz/edit"}|}
  in
  let run cfg =
    write "budget/lfm.json" cfg;
    match Lfm_site.Discover.discover Project.fs root with
    | Ok p -> Some (Build.compile p)
    | Error _ -> None
  in
  let paths l = List.map (fun (o : Output.t) -> o.path) l in
  let body l path =
    match List.find_opt (fun (o : Output.t) -> o.path = path) l with
    | Some { body = Bytes b; _ } -> b
    | _ -> ""
  in
  let quiet (r : Build.result) =
    List.filter
      (fun (d : Lfm_base.Diagnostic.t) ->
        String.starts_with ~prefix:"spreadsheet." (Lfm_base.Rule_id.to_string d.rule)
        && d.severity = Lfm_base.Severity.Error)
      r.findings
    = []
  in
  match
    ( run
        ({|{"title":"Budget","deliverables":{"spreadsheet":{"path":"q7m2xk9vbp4tw8rn","version":"1.0",|}
       ^ sheets ^ "}}}"),
      run ({|{"title":"Budget","deliverables":{"spreadsheet":{"sell":"shops",|} ^ sheets ^ "}}}") )
  with
  | Some page, Some shops ->
      let o = paths page.outputs and d = paths shops.distribution in
      let index = body page.outputs "q7m2xk9vbp4tw8rn/index.html" in
      quiet page && quiet shops
      && List.for_all
           (fun f -> List.mem ("q7m2xk9vbp4tw8rn/" ^ f) o)
           [
             "index.html";
             "paycheck-monthly-budget-en.xlsx";
             "paycheck-monthly-budget-en-example.xlsx";
             "paycheck-monthly-budget-en-start.pdf";
             "haushaltsbuch-de-start.pdf";
           ]
      && Lfm_base.Text.contains index "Make my Google Sheets copy (EN)"
      && Lfm_base.Text.contains index "Start guide DE (PDF)"
      && List.mem "budget/spreadsheet/en.html" (paths page.previews)
      && List.mem "budget/spreadsheet/de-example.html" (paths page.previews)
      && page.distribution = []
      && List.for_all
           (fun f -> List.mem ("budget/spreadsheet/" ^ f) d)
           [
             "en/paycheck-monthly-budget-en.xlsx";
             "en/paycheck-monthly-budget-en-example.xlsx";
             "de/haushaltsbuch-de-start.pdf";
             "en/images/01-dashboard.jpg";
             "en/images/07-works-with.jpg";
             "de/images/01-uebersicht.jpg";
             "en/stores/etsy.md";
             "en/stores/gumroad.md";
             "en/stores/payhip.md";
             "de/stores/ko-fi.md";
             "en/README.md";
             "de/README.md";
           ]
      && Lfm_base.Text.contains
           (body shops.distribution "budget/spreadsheet/en/stores/etsy.md")
           "Designed by a seller"
      (* No shop's description mentions AI. *)
      && List.for_all
           (fun p ->
             let g = body shops.distribution p in
             let d =
               String.sub g 0
                 (Option.value ~default:(String.length g) (Lfm_base.Text.find g "## Before"))
             in
             (not (Lfm_base.Text.contains d " AI " || Lfm_base.Text.contains d " KI"))
             (* The declared use goes to the shop's own questions, as the guide says. *)
             && Lfm_base.Text.contains g "AI use, for the shop's own questions")
           [
             "budget/spreadsheet/en/stores/etsy.md";
             "budget/spreadsheet/de/stores/etsy.md";
             "budget/spreadsheet/en/stores/gumroad.md";
             "budget/spreadsheet/en/stores/payhip.md";
             "budget/spreadsheet/de/stores/ko-fi.md";
           ]
      && Lfm_base.Text.contains
           (body shops.distribution "budget/spreadsheet/de/stores/etsy.md")
           "12.00 EUR"
      && not (List.exists (fun p -> String.ends_with ~suffix:".xlsx" p) (paths shops.outputs))
  | _ -> false

(* A page with the example paper, its lfm.json and its page.html. *)

let%fixture scoped f =
  Lfm_testkit.with_temp_dir "lfm-scope" @@ fun root ->
  let file = Filename.concat root in
  let write path body = Lfm_base.Fs.write_atomic (file path) body in
  write "lfm-root.json" {|{"url":"https://t.test","language":"en","seller":{"name":"Fox"}}|};
  write "a/page.html" "{{ broken_page }}";
  write "a/lfm.json"
    {|{"title":"Plan","deliverables":{
    "printable":{"path":"q7m2xk9vbp4tw8rn","papers":["a4"]},
    "printable-extra":{"name":"Additional","path":"ftwkvnxnk2px4yyu","papers":["a4"]},
    "printable-bad":{"name":false},
    "bundle":{"name":"Starter kit","path":"42kn42hg2puy8t3n","units":["printable","printable-extra"]}}}|};
  let folder id = "a/deliverables/" ^ id in
  let source id = folder id ^ "/printable.html" in
  List.iter
    (fun id -> write (source id) "<section><h1>Plan</h1><p>Write here.</p></section>")
    [ "printable"; "printable-extra" ];
  write (source "printable-bad") "{{ broken_sibling }}";
  let run ids = Compile.targets (List.map (fun id -> file (folder id)) ids) in
  Fun.protect ~finally:(fun () -> Lfm_base.Stage.forget root) @@ fun () -> f file write run

let%test
    "one download alone publishes despite page and sibling errors, errors never swap [budget \
     1000ms: scoped PDF and two failed builds]" =
  scoped @@ fun file write run ->
  let module Fs = Lfm_base.Fs in
  List.iter
    (fun path -> write ("_output/" ^ path) ("keep " ^ path))
    [
      "a/index.html"; "robots.txt"; "sitemap.xml"; "_assets/one.png"; "ftwkvnxnk2px4yyu/index.html";
    ];
  write "_public/unrelated.txt" "outside";
  let snapshot () =
    Fs.files_under (file "_output")
    |> List.map (fun path -> (path, Fs.read_exn (file ("_output/" ^ path))))
  in
  let before = snapshot () in
  let ok = run [ "printable" ] in
  let after = snapshot () in
  let bad = run [ "printable-bad" ] in
  let missing = run [ "printable-missing" ] in
  ok.pages = 0 && ok.briefs = [] && ok.published <> []
  && List.length ok.deliverables = 1
  && List.filter (fun (path, _) -> not (String.starts_with ~prefix:"q7m2xk9vbp4tw8rn/" path)) after
     = before
  && List.mem_assoc "q7m2xk9vbp4tw8rn/index.html" after
  && List.mem_assoc "q7m2xk9vbp4tw8rn/plan-a4.pdf" after
  && bad.published = [] && missing.published = [] && missing.findings <> []
  && List.exists
       (fun (d : Lfm_base.Diagnostic.t) -> Lfm_base.Text.contains d.message "broken_sibling")
       bad.findings
  && snapshot () = after

let%test
    "the bundle builds only its named units and checks their errors [budget 1500ms: two PDFs, a \
     rebuilt unit and a bundle]" =
  scoped @@ fun file write run ->
  let bundle = run [ "bundle" ] in
  let files = Lfm_base.Fs.files_under (file "_output") in
  write "a/deliverables/printable-extra/printable.html" "{{ broken_unit }}";
  let bad = run [ "bundle" ] in
  bundle.published <> []
  && List.length bundle.deliverables = 1
  && files
     = List.map (( ^ ) "42kn42hg2puy8t3n/") [ "additional-a4.pdf"; "index.html"; "plan-a4.pdf" ]
  && bad.published = []
  && List.exists
       (fun (d : Lfm_base.Diagnostic.t) -> Lfm_base.Text.contains d.message "broken_unit")
       bad.findings

let%test
    "targets union by product ID, a page includes all its products [budget 1500ms: two PDFs and a \
     page]" =
  scoped @@ fun file _ run ->
  let pair = run [ "printable-extra"; "printable"; "printable-extra" ] in
  let page = Compile.targets [ file "a/deliverables/printable"; file "a" ] in
  pair.pages = 0 && pair.published <> []
  && List.length pair.deliverables = 2
  && page.pages = 1
  && List.length page.deliverables = 4
  && page.published = []
  && List.for_all
       (fun name ->
         List.exists
           (fun (d : Lfm_base.Diagnostic.t) -> Lfm_base.Text.contains d.message name)
           page.findings)
       [ "broken_page"; "broken_sibling" ]

let%test "a targeted download cannot take a sibling's folder [budget 500ms: one printed PDF]" =
  scoped @@ fun file write run ->
  let path = "_output/q7m2xk9vbp4tw8rn/index.html" in
  write path "the first product";
  write "a/lfm.json"
    {|{"title":"Plan","deliverables":{
    "printable":{"path":"q7m2xk9vbp4tw8rn","papers":["a4"]},
    "printable-extra":{"path":"q7m2xk9vbp4tw8rn","papers":["a4"]}}}|};
  let s = run [ "printable-extra" ] in
  s.published = []
  && Lfm_base.Fs.read (file path) = Some "the first product"
  && List.exists
       (fun (d : Lfm_base.Diagnostic.t) -> Lfm_base.Rule_id.to_string d.rule = "deliver.path")
       s.findings
