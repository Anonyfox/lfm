(* lfm check: read the target, pair it with its source when there is one, check, compare. *)
open Lfm_base

(* The research and concept findings of a paired source (section 12): a check of the output reports
   what its brief says, as lfm compile does. *)
let brief (built : Build.result) =
  List.filter
    (fun (d : Diagnostic.t) ->
      let id = Rule_id.to_string d.rule in
      String.starts_with ~prefix:"research." id || String.starts_with ~prefix:"concept." id)
    built.findings

type summary = {
  target : string;
  pages : int;
  source : string option;
  findings : Diagnostic.t list;
  skipped : (string * string) list;
  pages_seen : Lfm_check.Site.page list;  (** What the report says of each page. *)
}

let is_url t = Text.contains t "://"

(* The profile an output folder was built under, by its name: _output-preview/, output-preview/. *)
let profile_of dir =
  let name = Filename.basename (Fs.absolute dir) in
  List.find_map
    (fun prefix ->
      if String.starts_with ~prefix name then
        let p =
          String.sub name (String.length prefix) (String.length name - String.length prefix)
        in
        if Lfm_site.Discover.profile_name p then Some p else None
      else None)
    [ "_output-"; "output-" ]

(* The source beside an output folder: a standalone page's output/, a site's _output/, or a
   profile's of either. *)
let beside dir =
  let dir = Fs.absolute dir in
  let parent = Filename.dirname dir in
  let site = String.starts_with ~prefix:"_" (Filename.basename dir) in
  match (Filename.basename dir, profile_of dir) with
  | ("output", _ | _, Some _) when (not site) && Sys.file_exists (Filename.concat parent "lfm.json")
    ->
      Some parent
  | ("_output", _ | _, Some _) when site && Sys.file_exists (Filename.concat parent "lfm-root.json")
    ->
      Some parent
  | _ -> None

(* What needs a source's config, and does not run without one. *)
let without_source =
  [
    ("commerce.discovery", "the offers live in the source's config: pair it with --source");
    ("commerce.config", "the offers live in the source's config: pair it with --source");
    ("build.stale", "there is no source to compare with");
  ]

(* Output files that differ from a fresh in-memory build: changed, added or removed. *)
let stale dir (r : Build.result) =
  let built = Hashtbl.create 64 in
  List.iter (fun (o : Output.t) -> Hashtbl.replace built o.path o.body) r.outputs;
  let on_disk =
    List.filter (fun rel -> not (String.length rel > 0 && rel.[0] = '.')) (Fs.files_under dir)
  in
  let changed =
    List.filter_map
      (fun (o : Output.t) ->
        let want = Output.read o.body in
        let have = Fs.read (Filename.concat dir o.path) in
        if want = have then None else Some o.path)
      r.outputs
  in
  let extra = List.filter (fun rel -> not (Hashtbl.mem built rel)) on_disk in
  List.sort_uniq compare (changed @ extra)

(* ── URLs ── *)

let references = Foreign.references
let css_references = Foreign.css_references

let charset_of content_type =
  match Text.find (String.lowercase_ascii content_type) "charset=" with
  | Some k ->
      Some (String.trim (String.sub content_type (k + 8) (String.length content_type - k - 8)))
  | None -> None

(* What of a fetched page's files the engine loads: stylesheets, fonts, scripts, and images, which
   pages lay out at their natural size and paint (as for a folder); an image by its extension or by
   the type it was served with ([image], a CDN's ?w=800). *)
let engine_loads ~image u =
  let p = match String.index_opt u '?' with Some k -> String.sub u 0 k | None -> u in
  Ext.styling p || Ext.scripted p || Ext.image p || image

let%test "a fetched page's images reach the engine, by extension or by served type" =
  List.for_all
    (fun u -> engine_loads ~image:false u)
    [
      "https://x.dev/s.css";
      "https://x.dev/a.js";
      "https://x.dev/f.woff2";
      "https://x.dev/logo.png?v=2";
    ]
  && engine_loads ~image:true "https://cdn.x.dev/img?id=3&w=800"
  && (not (engine_loads ~image:false "https://cdn.x.dev/img?id=3"))
  && not (engine_loads ~image:false "https://x.dev/about.html")

let url_site ?origin ?bytes target =
  (* Bytes given (a page on stdin with its URL): only what it loads is fetched. *)
  let page_response () =
    match bytes with
    | Some b ->
        [
          {
            Lfm_native.Http.url = target;
            final = target;
            status = 200;
            content_type = "text/html";
            robots = [];
            body = Ok b;
          };
        ]
    | None -> Fetch.get [ target ]
  in
  let fail m =
    Error
      [
        Rule.report Compile_rules.check_read m
          ~fix:"Check that the URL answers with an HTML page, within lfm's limits (8 MiB a file).";
      ]
  in
  match page_response () with
  | [ { body = Error e; _ } ] -> fail (Printf.sprintf "%s did not answer: %s." target e)
  | [ { status; _ } ] when status < 200 || status >= 300 ->
      fail (Printf.sprintf "%s answered HTTP %d." target status)
  | [ ({ body = Ok bytes; _ } as page) ] -> (
      match Href.parse page.final with
      | Error _ -> fail (target ^ " is not a URL lfm check can read.")
      | Ok final ->
          (* --origin: a loopback dev server judged as the public origin it stands for. *)
          let local_origin =
            final.scheme ^ "://" ^ Href.host_string final
            ^ match final.port with Some p -> ":" ^ string_of_int p | None -> ""
          in
          let public u =
            match origin with
            | Some o when String.starts_with ~prefix:local_origin u ->
                let o =
                  if String.ends_with ~suffix:"/" o then String.sub o 0 (String.length o - 1) else o
                in
                o
                ^ String.sub u (String.length local_origin)
                    (String.length u - String.length local_origin)
            | _ -> u
          in
          let first = List.sort_uniq compare (references bytes final) in
          let first = List.filteri (fun k _ -> k < Foreign.limits.files - 1) first in
          let got = Fetch.get first in
          let css =
            List.filter
              (fun (f : Lfm_native.Http.response) ->
                Text.contains (String.lowercase_ascii f.content_type) "css"
                || String.ends_with ~suffix:".css" f.url)
              got
          in
          let second =
            List.sort_uniq compare
              (List.concat_map
                 (fun (f : Lfm_native.Http.response) ->
                   match (f.body, Href.parse f.final) with
                   | Ok b, Ok base -> css_references b base
                   | _ -> [])
                 css)
            |> List.filter (fun u -> not (List.mem u first))
          in
          let second =
            List.filteri (fun k _ -> k < Foreign.limits.files - 1 - List.length first) second
          in
          let more = Fetch.get second in
          let table = Hashtbl.create 64 and total = ref (String.length bytes) in
          let images = Hashtbl.create 16 in
          List.iter
            (fun (f : Lfm_native.Http.response) ->
              match f.body with
              | Ok b
                when f.status >= 200 && f.status < 300
                     && !total + String.length b <= Foreign.limits.total ->
                  total := !total + String.length b;
                  Hashtbl.replace table (public f.url) b;
                  if f.final <> "" then Hashtbl.replace table (public f.final) b;
                  (* An image is one by its type, whatever its URL says (a CDN's ?w=800). *)
                  if String.starts_with ~prefix:"image/" (String.lowercase_ascii f.content_type)
                  then begin
                    Hashtbl.replace images (public f.url) ();
                    if f.final <> "" then Hashtbl.replace images (public f.final) ()
                  end
              | _ -> ())
            (got @ more);
          let key u =
            match Href.parse u with Ok h -> Href.href (Href.without_fragment h) | Error _ -> u
          in
          let file u = Hashtbl.find_opt table (key u) in
          let shipped u =
            Option.map
              (fun b ->
                {
                  Lfm_check.Page.bytes = String.length b;
                  pixels =
                    (match Lfm_check.Image_head.read b with
                    | Some { format; size } when format <> Svg -> size
                    | _ -> None);
                })
              (file u)
          in
          let is_style u = engine_loads ~image:(Hashtbl.mem images u) u in
          let styles =
            Hashtbl.fold
              (fun u b acc ->
                if is_style u then { Lfm_native.Style.url = u; data = b } :: acc else acc)
              table []
          in
          Ok
            {
              Foreign.pages =
                [
                  {
                    file = target;
                    served = public page.final;
                    bytes;
                    charset = charset_of page.content_type;
                    robots_header = page.robots;
                  };
                ];
              file;
              shipped;
              made =
                (fun u ->
                  if String.starts_with ~prefix:"data:" u then Lfm_native.Provenance.of_data_url u
                  else
                    Option.fold ~none:Lfm_native.Provenance.Unknown
                      ~some:Lfm_native.Provenance.of_string (file u));
              styles;
              (* Which other files exist is unknown here: a script's request for one is unverified. *)
              paths = [];
              sitemap = None;
            })
  | _ -> fail "The fetcher answered another number of files than asked."

(* A text file: its prose through the copy rules. Without an lfm.json, the project's copy config and
   every page rule do not apply. *)
(* A source compiled as lfm compile compiles it, under the site's lock: a compile beside it cannot
   sweep the image cache this one's output links to, or write the index it reads. *)
let compiled ?profile ~par project =
  let root =
    match project with Lfm_site.Discover.Standalone p -> p.dir | Site { root; _ } -> root
  in
  match Lock.with_lock ~root (fun () -> Build.compile ?profile ~par project) with
  | Ok built -> Ok built
  | Error (Lock.Busy m | Cannot_open m) ->
      Error
        [
          Rule.report Compile_rules.failed m
            ~fix:"Wait for that compile to finish, then check again.";
        ]

let text_file ?lang target =
  let fail ds =
    { target; pages = 0; source = None; findings = ds; skipped = []; pages_seen = [] }
  in
  let size = try (Unix.stat target).st_size with Unix.Unix_error _ -> 0 in
  if size > Foreign.limits.per_file then
    fail
      [
        Rule.report Compile_rules.check_read
          (target ^ " is larger than the 8 MiB lfm check reads per file.")
          ~fix:"Check a smaller file, or split it.";
      ]
  else
    match Fs.read target with
    | None ->
        fail
          [
            Rule.report Compile_rules.check_read (target ^ " cannot be read.")
              ~fix:"Check its permissions.";
          ]
    | Some text ->
        let blocks =
          if Filename.check_suffix (String.lowercase_ascii target) ".md" then
            Lfm_lang.Prose.of_markdown text
          else Lfm_lang.Prose.of_text text
        in
        {
          target;
          pages = 1;
          source = None;
          findings = Lfm_check.Text_check.check ~file:target ?lang blocks;
          pages_seen = [];
          skipped =
            List.map
              (fun r -> (r, "a text file has no lfm.json for copyBans, copyRequires and copyAllow"))
              [ "copy.banned"; "copy.avoided"; "copy.required"; "copy.wanted"; "copy.config" ];
        }

let text_target t =
  let t = String.lowercase_ascii t in
  Filename.check_suffix t ".txt" || Filename.check_suffix t ".md"

let run ?(par = Lfm_par.sequential) ?origin ?source ?lang ?intensity target =
  let fail ds =
    { target; pages = 0; source = None; findings = ds; skipped = []; pages_seen = [] }
  in
  if
    (not (is_url target))
    && text_target target && Sys.file_exists target
    && not (Sys.is_directory target)
  then text_file ?lang target
  else if is_url target then
    match url_site ?origin target with
    | Error ds -> fail ds
    | Ok site -> (
        match source with
        | None ->
            let findings, pages_seen = Foreign.check_scored ~par ?intensity site in
            { target; pages = 1; source = None; findings; skipped = without_source; pages_seen }
        | Some src -> (
            let src = Fs.absolute src in
            match Lfm_site.Discover.discover Project.fs src with
            | Error ds -> { (fail ds) with source = Some src }
            | Ok project -> (
                match compiled ~par project with
                | Error ds -> { (fail ds) with source = Some src }
                | Ok built ->
                    (* The page's output file from its URL path: / is index.html, /a/ is a/index.html. *)
                    let output_of served =
                      match Href.parse served with
                      | Ok h ->
                          let p =
                            if String.length h.path > 0 then
                              String.sub h.path 1 (String.length h.path - 1)
                            else ""
                          in
                          if p = "" || String.ends_with ~suffix:"/" p then p ^ "index.html" else p
                      | Error _ -> ""
                    in
                    let configs = Hashtbl.create 64 in
                    List.iter (fun (path, c) -> Hashtbl.replace configs path c) built.configs;
                    let served = (List.hd site.pages).served in
                    let config f =
                      if f = target then Hashtbl.find_opt configs (output_of served) else None
                    in
                    let findings, pages_seen = Foreign.check_scored ~par ?intensity ~config site in
                    {
                      target;
                      pages = 1;
                      source = Some src;
                      findings = findings @ brief built;
                      skipped = [];
                      pages_seen;
                    })))
  else if not (Sys.file_exists target) then
    fail
      [
        Rule.report Compile_rules.check_read (target ^ " does not exist.")
          ~fix:"Name a built page, an output folder or a URL.";
      ]
  else
    let dir, page =
      if Sys.is_directory target then (target, None)
      else (Filename.dirname target, Some (Filename.basename target))
    in
    (* A single page is read with only what it loads; a folder, whole. *)
    match
      match page with
      | Some _ -> Foreign.page_file ?origin target
      | None -> Foreign.folder ?origin dir
    with
    | Error ds -> fail ds
    | Ok site -> (
        if site.pages = [] then
          fail
            [
              Rule.report Compile_rules.check_read
                (target ^ " is not an HTML page.")
                ~fix:"Name an .html file or a folder of them.";
            ]
        else
          let source =
            match source with
            | Some s -> Some (Fs.absolute s)
            | None -> if page = None then beside dir else None
          in
          match source with
          | None ->
              let findings, pages_seen = Foreign.check_scored ~par ?intensity site in
              {
                target;
                pages = List.length site.pages;
                source = None;
                findings;
                skipped = without_source;
                pages_seen;
              }
          | Some src -> (
              match Lfm_site.Discover.discover Project.fs src with
              | Error ds -> { (fail ds) with source = Some src }
              | Ok project -> (
                  match compiled ?profile:(profile_of dir) ~par project with
                  | Error ds -> { (fail ds) with source = Some src }
                  | Ok built ->
                      let configs = Hashtbl.create 64 in
                      List.iter (fun (path, c) -> Hashtbl.replace configs path c) built.configs;
                      let findings, pages_seen =
                        Foreign.check_scored ~par ?intensity ~config:(Hashtbl.find_opt configs) site
                      in
                      let changed = if page = None then stale dir built else [] in
                      let stale =
                        match changed with
                        | [] -> []
                        | l ->
                            let shown = List.filteri (fun k _ -> k < 5) l in
                            [
                              Rule.at Compile_rules.stale dir
                                (Printf.sprintf
                                   "The output differs from what %s compiles to now: %s%s."
                                   (Filename.basename src) (String.concat ", " shown)
                                   (if List.length l > 5 then
                                      Printf.sprintf " and %d more" (List.length l - 5)
                                    else ""))
                                ~fix:"Run lfm compile, then check again.";
                            ]
                      in
                      {
                        target;
                        pages = List.length site.pages;
                        source = Some src;
                        findings = stale @ findings @ brief built;
                        skipped = [];
                        pages_seen;
                      })))

(* ── Tests ── *)

let%test "a text file is checked with the copy rules; its skipped rules are named one by one" =
  Lfm_testkit.with_temp_dir "lfm-text" @@ fun dir ->
  let f = Filename.concat dir "notes.md" in
  Fs.write_atomic f "# Notes\n\nUnlock your full potential with our course today.\n";
  let s = run ~lang:"en" f in
  s.pages = 1
  && List.exists (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "copy.tells") s.findings
  && List.mem_assoc "copy.banned" s.skipped
  && List.mem_assoc "copy.config" s.skipped

let%test
    "an output folder is paired with its source: its config, and what it compiles to now [budget \
     600ms: a compile and a check]" =
  Lfm_testkit.with_temp_dir "lfm-inspect" @@ fun dir ->
  let write rel s =
    Fs.mkdir_p (Filename.dirname (Filename.concat dir rel));
    Fs.write_atomic (Filename.concat dir rel) s
  in
  write "lfm.json"
    {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev","rules":{"perf.viewport":"off"}}|};
  write "page.html"
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>T</h1><p>Hello.</p></main></body></html>|};
  match Lfm_site.Discover.discover Project.fs dir with
  | Error _ -> false
  | Ok p ->
      let r = Build.compile p in
      List.iter
        (fun (o : Output.t) ->
          match o.body with
          | Bytes b -> write ("output/" ^ o.path) b
          | Copy f | Link f -> write ("output/" ^ o.path) (Option.get (Fs.read f.src)))
        r.outputs;
      let s = run (Filename.concat dir "output") in
      let fresh =
        s.source = Some dir
        && not
             (List.exists
                (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "build.stale")
                s.findings)
      in
      let viewport_off =
        not
          (List.exists
             (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "perf.viewport")
             s.findings)
      in
      write "output/extra.html" "<p>old</p>";
      let s2 = run (Filename.concat dir "output") in
      fresh && viewport_off
      && List.exists
           (fun (d : Diagnostic.t) ->
             Rule_id.to_string d.rule = "build.stale" && Text.contains d.message "extra.html")
           s2.findings
      && (run (Filename.concat dir "output/index.html")).pages = 1
      && (run ~source:dir (Filename.concat dir "nope")).pages = 0

let%test
    "a profile builds beside the site's own output from overlays, and lfm check pairs its folder \
     with that profile [budget 900ms: three compiles and a check]" =
  Lfm_testkit.with_temp_dir "lfm-profile" @@ fun root ->
  let w rel s = Fs.write_atomic (Filename.concat root rel) s in
  w "lfm-root.json"
    {|{"url":"https://c.dev","language":"en","description":"A test site.","shop":"https://buy.live/x"}|};
  w "lfm-root.preview.json"
    {|{"shop":"https://buy.test/x","indexing":false,"rules":{"seo.indexability":"off"}}|};
  w "a/lfm.json" {|{"title":"A","updated":"2026-01-02"}|};
  w "a/page.html"
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}">{% if site.indexing is defined %}<meta name="robots" content="noindex">{% endif %}</head><body><main><h1>T</h1><p><a href="{{ site.shop }}">Buy</a></p></main></body></html>|};
  let errors (s : Compile.summary) =
    List.filter (fun (d : Diagnostic.t) -> d.severity = Severity.Error) s.findings
  in
  let plain = Compile.targets [ root ] in
  let read rel = Fs.read_exn (Filename.concat root rel) in
  let own = read "_output/a/index.html" and record = read ".lfm/updated" in
  w "a/page.html" (Text.replace_all (read "a/page.html") ~sub:"<p><a" ~by:"<p>New words. <a");
  let preview = Compile.targets ~profile:"preview" [ root ] in
  let shown = read "_output-preview/a/index.html" in
  let unknown = Compile.targets ~profile:"prevew" [ root ] in
  let checked = run (Filename.concat root "_output-preview") in
  errors plain = []
  && errors preview = []
  && Text.contains shown "noindex" && Text.contains shown "buy.test"
  && (not (Text.contains own "noindex"))
  && Text.contains own "buy.live"
  && read "_output/a/index.html" = own
  && read ".lfm/updated" = record
  && (not
        (List.exists
           (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "seo.updated")
           preview.findings))
  && List.exists
       (fun (d : Diagnostic.t) ->
         Text.contains d.message "No config of this project has a \"prevew\" profile.")
       unknown.findings
  && List.exists
       (fun (d : Diagnostic.t) ->
         Rule_id.to_string d.rule = "fmt.unformatted"
         &&
         match d.location with
         | Some l -> Filename.basename l.file = "lfm-root.preview.json"
         | None -> false)
       preview.findings
  && (match Lfm_site.Discover.discover Project.fs root with
    | Ok p -> List.mem (Filename.concat root "lfm-root.preview.json") (Fmt.run p).changed
    | Error _ -> false)
  && checked.source = Some root
  && not
       (List.exists
          (fun (d : Diagnostic.t) ->
            List.mem (Rule_id.to_string d.rule) [ "build.stale"; "seo.indexability" ])
          checked.findings)
