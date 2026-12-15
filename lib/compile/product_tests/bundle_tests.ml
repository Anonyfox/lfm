open! Lfm_compile

let%fixture with_paper ?(budget = false) ?(papers = [ "paper" ]) ~cfg ~body f =
  Lfm_testkit.with_temp_dir "lfm-goods" @@ fun root ->
  let write rel s =
    Lfm_base.Fs.mkdir_p (Filename.dirname (Filename.concat root rel));
    Lfm_base.Fs.write_atomic (Filename.concat root rel) s
  in
  let src = "../../paper/testdata/example" in
  List.iter
    (fun folder ->
      List.iter
        (fun rel ->
          match Lfm_base.Fs.read (Filename.concat src rel) with
          | Some s -> write ("deliverables/" ^ folder ^ "/" ^ rel) s
          | None -> failwith rel)
        (Lfm_base.Fs.files_under src))
    papers;
  if budget then
    List.iter
      (fun rel ->
        match Lfm_base.Fs.read (Filename.concat "../../spreadsheet/testdata/budget" rel) with
        | Some s -> write ("deliverables/spreadsheet/" ^ rel) s
        | None -> failwith rel)
      (Lfm_base.Fs.files_under "../../spreadsheet/testdata/budget");
  let run cfg body =
    write "lfm.json"
      ({|{"title":"Deflate Levels","url":"https://t.test","language":"en","description":"A short empirical paper.","seller":{"name":"Riverside Systems Lab"},|}
     ^ cfg ^ "}");
    write "page.html"
      ({|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1>|}
     ^ body ^ "</main></body></html>");
    match Lfm_site.Discover.discover Project.fs root with
    | Error _ -> failwith "discover"
    | Ok p -> Build.compile p
  in
  f (run cfg body) run

let%fixture rules (r : Build.result) =
  List.map (fun (d : Lfm_base.Diagnostic.t) -> Lfm_base.Rule_id.to_string d.rule) r.findings

let%fixture paths (r : Build.result) = List.map (fun (o : Output.t) -> o.path) r.outputs

let%fixture body (r : Build.result) path =
  List.find_map
    (fun (o : Output.t) -> match o.body with Bytes b when o.path = path -> Some b | _ -> None)
    r.outputs

let%test
    "a free paper is a page of the site: public, in the sitemap, linked from the page, an orphan \
     until it is, and never priced [budget 2500ms: three compiles of a printed paper]" =
  with_paper ~cfg:{|"deliverables":{"paper":{"sell":"free","path":"deflate-paper"}}|}
    ~body:{|<p><a href="/deflate-paper/">Read the paper</a></p>|}
  @@ fun r run ->
  let page = Option.value ~default:"" (body r "deflate-paper/index.html") in
  let sitemap = Option.value ~default:"" (body r "sitemap.xml") in
  let unlinked = run {|"deliverables":{"paper":{"sell":"free","path":"deflate-paper"}}|} "" in
  let priced =
    run
      {|"offers":{"p":{"price":{"amountMinor":900,"currency":"EUR"}}},"deliverables":{"paper":{"sell":"free","path":"deflate-paper","offer":"p"}}|}
      ""
  in
  (not
     (List.exists
        (fun x -> List.mem x [ "links.unknown"; "links.orphan"; "deliver.leak"; "deliver.path" ])
        (rules r)))
  && List.mem "deflate-paper/how-much-do-the-higher-deflate-levels-buy.pdf" (paths r)
  && Lfm_base.Text.contains page {|<link rel="canonical" href="https://t.test/deflate-paper/">|}
  && Lfm_base.Text.contains page {|"@type":"ScholarlyArticle"|}
  && Lfm_base.Text.contains page
       {|<meta name="citation_pdf_url" content="https://t.test/deflate-paper/how-much-do-the-higher-deflate-levels-buy.pdf">|}
  && Lfm_base.Text.contains page {|<a href="/">More from |}
  && (not (Lfm_base.Text.contains page "noindex"))
  && Lfm_base.Text.contains sitemap "<loc>https://t.test/deflate-paper/</loc>"
  && List.mem "links.orphan" (rules unlinked)
  && List.mem "paper.config" (rules priced)

let%test
    "a page holds two products of one kind by their folders: one sold, one free, each with its own \
     settings, and a bundle names one by its folder [budget 3000ms: two compiles of two printed \
     papers]" =
  with_paper ~papers:[ "paper"; "paper-sample" ]
    ~cfg:
      {|"deliverables":{"paper":{"path":"p4k8qz2vbx7kw9rn3hcd"},"paper-sample":{"sell":"free","path":"deflate-sample"}}|}
    ~body:{|<p><a href="/deflate-sample/">A free sample</a></p>|}
  @@ fun r run ->
  let bundled =
    run
      {|"deliverables":{"paper":{"sell":"bundle"},"paper-sample":{"sell":"bundle"},"bundle-both":{"name":"Both","path":"b7m2x9q4w8e3r6t5y1u0","units":["paper-sample","paper"]}}|}
      ""
  in
  List.mem "p4k8qz2vbx7kw9rn3hcd/index.html" (paths r)
  && List.mem "deflate-sample/index.html" (paths r)
  && (not
        (List.exists
           (fun x ->
             List.mem x [ "config.invalid"; "deliver.path"; "links.unknown"; "links.orphan" ])
           (rules r)))
  && List.length
       (List.filter (fun (d : Build.deliverable) -> d.kind = Lfm_deliver.Kind.Paper) r.deliverables)
     = 2
  && List.mem "b7m2x9q4w8e3r6t5y1u0/index.html" (paths bundled)
  && not (List.exists (fun x -> String.starts_with ~prefix:"bundle." x) (rules bundled))

let%test
    "a bundle sells its units' files on one download page, each under its name; a unit sold only \
     in the bundle ships nowhere else, and a bundle of one is an error [budget 4000ms: three \
     compiles of a paper and a workbook]" =
  with_paper ~budget:true
    ~cfg:
      {|"deliverables":{"paper":{"sell":"bundle"},"spreadsheet":{"path":"s7m2x9q4w8e3r6t5y1u0"},"bundle":{"name":"Deflate Kit","path":"b7m2x9q4w8e3r6t5y1u0"}}|}
    ~body:""
  @@ fun r run ->
  let page = Option.value ~default:"" (body r "b7m2x9q4w8e3r6t5y1u0/index.html") in
  let one =
    run
      {|"deliverables":{"paper":{"sell":"bundle"},"spreadsheet":{"path":"s7m2x9q4w8e3r6t5y1u0"},"bundle":{"name":"Kit","units":["paper"],"path":"b7m2x9q4w8e3r6t5y1u0"}}|}
      ""
  in
  let orphaned =
    run {|"deliverables":{"paper":{"sell":"bundle"},"spreadsheet":{"path":"s7m2x9q4w8e3r6t5y1u0"}}|}
      ""
  in
  let leaked =
    run
      {|"deliverables":{"paper":{"sell":"bundle"},"spreadsheet":{"path":"s7m2x9q4w8e3r6t5y1u0"},"bundle":{"name":"Deflate Kit","path":"b7m2x9q4w8e3r6t5y1u0"}}|}
      {|<a href="/b7m2x9q4w8e3r6t5y1u0/">kit</a>|}
  in
  (not
     (List.exists (fun x -> String.starts_with ~prefix:"bundle." x || x = "deliver.path") (rules r)))
  && List.mem "b7m2x9q4w8e3r6t5y1u0/how-much-do-the-higher-deflate-levels-buy.pdf" (paths r)
  && List.exists
       (fun p ->
         String.starts_with ~prefix:"b7m2x9q4w8e3r6t5y1u0/" p && Filename.check_suffix p ".xlsx")
       (paths r)
  && List.exists (fun p -> String.starts_with ~prefix:"s7m2x9q4w8e3r6t5y1u0/" p) (paths r)
  && (not
        (List.exists
           (fun p ->
             Filename.check_suffix p ".pdf"
             && (not (String.starts_with ~prefix:"b7m2x9q4w8e3r6t5y1u0/" p))
             && not (String.starts_with ~prefix:"s7m2x9q4w8e3r6t5y1u0/" p))
           (paths r)))
  && Lfm_base.Text.contains page "<h2>How Much Do the Higher DEFLATE Levels Buy?</h2>"
  && Lfm_base.Text.contains page "noindex"
  && List.exists
       (fun (d : Build.deliverable) -> d.kind = Lfm_deliver.Kind.Bundle && d.name = "Deflate Kit")
       r.deliverables
  && List.mem "bundle.config" (rules one)
  && List.mem "bundle.config" (rules orphaned)
  && List.mem "deliver.leak" (rules leaked)

let%test
    "a paper compiles to its download page, PDF, web version and references behind its path, with \
     previews for lfm dev and the deliverable's pages in the report [budget 1500ms: one paper \
     checked, printed and proven]" =
  Lfm_testkit.with_temp_dir "lfm-paper-out" @@ fun root ->
  let write rel s =
    Lfm_base.Fs.mkdir_p (Filename.dirname (Filename.concat root rel));
    Lfm_base.Fs.write_atomic (Filename.concat root rel) s
  in
  write "lfm.json"
    {|{"title":"How Much Do the Higher DEFLATE Levels Buy?","url":"https://t.test","language":"en","description":"A short empirical paper.","seller":{"name":"Riverside Systems Lab"},"deliverables":{"paper":{"path":"p4k8qz2vbx7kw9rn3hcd"}}}|};
  write "page.html"
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1></main></body></html>|};
  let src = "../../paper/testdata/example" in
  List.iter
    (fun rel ->
      match Lfm_base.Fs.read (Filename.concat src rel) with
      | Some s -> write ("deliverables/paper/" ^ rel) s
      | None -> failwith rel)
    (Lfm_base.Fs.files_under src);
  match Lfm_site.Discover.discover Project.fs root with
  | Error _ -> false
  | Ok p ->
      let r = Build.compile p in
      let paths = List.map (fun (o : Output.t) -> o.path) r.outputs in
      let paper_findings =
        List.filter
          (fun (d : Lfm_base.Diagnostic.t) ->
            String.starts_with ~prefix:"paper." (Lfm_base.Rule_id.to_string d.rule))
          r.findings
      in
      List.iter (fun (d : Lfm_base.Diagnostic.t) -> prerr_endline d.message) paper_findings;
      paper_findings = []
      && List.for_all
           (fun f -> List.mem ("p4k8qz2vbx7kw9rn3hcd/" ^ f) paths)
           [
             "index.html";
             "how-much-do-the-higher-deflate-levels-buy.pdf";
             "how-much-do-the-higher-deflate-levels-buy.html";
             "references.bib";
           ]
      && List.mem "paper/paper.html" (List.map (fun (o : Output.t) -> o.path) r.previews)
      && List.exists
           (fun (d : Build.deliverable) ->
             d.kind = Lfm_deliver.Kind.Paper
             &&
             match d.editions with
             | [ (pdf, n) ] -> n > 0 && Filename.check_suffix pdf ".pdf"
             | _ -> false)
           r.deliverables
