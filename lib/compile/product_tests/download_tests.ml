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
