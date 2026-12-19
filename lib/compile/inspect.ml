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

type verdict = { file : string; errors : int; warnings : int }

type summary = {
  target : string;
  pages : int;
  source : string option;
  findings : Diagnostic.t list;
  skipped : (string * string) list;
  pages_seen : Lfm_check.Site.page list;  (** What the report says of each page. *)
  files : string list;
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

(* The pages a mounted folder ships are someone else's, shipped as they are: a check paired with
   the source leaves them out and says so. [output]: a page's output path. *)
let unmounted (built : Build.result) output (site : Foreign.site) =
  let mounted = Hashtbl.create 16 in
  List.iter (fun p -> Hashtbl.replace mounted p ()) built.mounted;
  let kept, left =
    List.partition (fun (p : Foreign.page) -> not (Hashtbl.mem mounted (output p))) site.pages
  in
  ( { site with pages = kept },
    match List.length left with
    | 0 -> []
    | n ->
        [
          ( Printf.sprintf "%d mounted page%s" n (if n = 1 then "" else "s"),
            "shipped as they are from folders lfm does not build" );
        ] )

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

let read_fail
    ?(fix = "Check that the URL answers with an HTML page, within lfm's limits (8 MiB a file).") m =
  Rule.report Compile_rules.check_read m ~fix

(* Pages fetched (each with the URL asked for) and what they load, fetched once for all of them:
   a stylesheet every page links is one request. The pages' bytes count first toward the total. *)
let site_of ?origin ?(given = false) (pages : (string * Lfm_native.Http.response * string) list) =
  let final_of (_, (r : Lfm_native.Http.response), _) = r.final in
  let local_origin =
    match Href.parse (final_of (List.hd pages)) with
    | Ok f -> (
        f.scheme ^ "://" ^ Href.host_string f
        ^ match f.port with Some p -> ":" ^ string_of_int p | None -> "")
    | Error _ -> ""
  in
  (* --origin: a loopback dev server judged as the public origin it stands for. *)
  let public u =
    match origin with
    | Some o when local_origin <> "" && String.starts_with ~prefix:local_origin u ->
        let o =
          if String.ends_with ~suffix:"/" o then String.sub o 0 (String.length o - 1) else o
        in
        o ^ String.sub u (String.length local_origin) (String.length u - String.length local_origin)
    | _ -> u
  in
  let page_urls =
    List.concat_map (fun (t, (r : Lfm_native.Http.response), _) -> [ t; r.final ]) pages
  in
  let first =
    List.concat_map
      (fun (_, (r : Lfm_native.Http.response), bytes) ->
        match Href.parse r.final with
        | Ok final ->
            List.filteri
              (fun k _ -> k < Foreign.limits.references - 1)
              (List.sort_uniq compare (references bytes final))
        | Error _ -> [])
      pages
    |> List.sort_uniq compare
    |> List.filter (fun u -> not (List.mem u page_urls))
  in
  (* Each origin's robots.txt, as Lighthouse asks for it from the page's final URL. *)
  let robots =
    List.filter_map
      (fun (_, (r : Lfm_native.Http.response), _) ->
        match Href.parse r.final with
        | Ok f ->
            Some
              (f.scheme ^ "://" ^ Href.host_string f
              ^ (match f.port with Some p -> ":" ^ string_of_int p | None -> "")
              ^ "/robots.txt")
        | Error _ -> None)
      pages
    |> List.sort_uniq compare
    |> List.filter (fun u -> not (List.mem u first || List.mem u page_urls))
  in
  let first = first @ robots in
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
  let more = Fetch.get second in
  let table = Hashtbl.create 64 and images = Hashtbl.create 16 in
  let total = ref (List.fold_left (fun n (_, _, b) -> n + String.length b) 0 pages) in
  List.iter
    (fun (f : Lfm_native.Http.response) ->
      match f.body with
      | Ok b
        when f.status >= 200 && f.status < 300 && !total + String.length b <= Foreign.limits.total
        ->
          total := !total + String.length b;
          Hashtbl.replace table (public f.url) b;
          if f.final <> "" then Hashtbl.replace table (public f.final) b;
          (* An image is one by its type, whatever its URL says (a CDN's ?w=800). *)
          if String.starts_with ~prefix:"image/" (String.lowercase_ascii f.content_type) then begin
            Hashtbl.replace images (public f.url) ();
            if f.final <> "" then Hashtbl.replace images (public f.final) ()
          end
      | _ -> ())
    (got @ more);
  let key u =
    match Href.parse u with Ok h -> Href.href (Href.without_fragment h) | Error _ -> u
  in
  (* How each fetched URL answered, under the URL asked and the one that answered. *)
  let answer_of (r : Lfm_native.Http.response) =
    { Lfm_check.Page.status = r.status; headers = r.headers; cookies = r.cookies }
  in
  let answers = Hashtbl.create 64 in
  List.iter
    (fun (r : Lfm_native.Http.response) ->
      (* One that did not answer is kept too, with status 0. *)
      Hashtbl.replace answers (key (public r.url)) (answer_of r);
      if r.final <> "" then Hashtbl.replace answers (key (public r.final)) (answer_of r))
    ((if given then [] else List.map (fun (_, r, _) -> r) pages) @ got @ more);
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
      (fun u b acc -> if is_style u then { Lfm_native.Style.url = u; data = b } :: acc else acc)
      table []
  in
  {
    Foreign.pages =
      List.map
        (fun (target, (r : Lfm_native.Http.response), bytes) ->
          {
            Foreign.file = target;
            served = public r.final;
            bytes;
            charset = charset_of r.content_type;
            fetched =
              (if given then None
               else Some { Lfm_check.Page.asked = target; final = r.final; answer = answer_of r });
          })
        pages;
    file;
    shipped;
    made =
      (fun u ->
        if String.starts_with ~prefix:"data:" u then Lfm_native.Provenance.of_data_url u
        else
          Option.fold ~none:Lfm_native.Provenance.Unknown ~some:Lfm_native.Provenance.of_string
            (file u));
    styles;
    (* Which other files exist is unknown here: a script's request for one is unverified. *)
    paths = [];
    answer = (fun u -> Hashtbl.find_opt answers (key u));
    sitemap = None;
  }

(* ── Sitemaps: the pages of a site, listed ── *)

(* Every <loc> of a sitemap or a sitemap index, in order. *)
let sitemap_locs xml =
  let rec go k acc =
    match Text.find ~from:k xml "<loc>" with
    | None -> List.rev acc
    | Some i -> (
        match Text.find ~from:(i + 5) xml "</loc>" with
        | None -> List.rev acc
        | Some j ->
            let u = Lfm_html.Html.unescape (String.trim (String.sub xml (i + 5) (j - i - 5))) in
            (* CDATA, as some generators write it. *)
            let u =
              if String.starts_with ~prefix:"<![CDATA[" u && String.ends_with ~suffix:"]]>" u then
                String.sub u 9 (String.length u - 12)
              else u
            in
            go (j + 6) (if u = "" then acc else u :: acc))
  in
  go 0 []

let is_sitemap body =
  (Text.contains body "<urlset" || Text.contains body "<sitemapindex")
  && not (Text.contains (String.lowercase_ascii body) "<html")

let ok (r : Lfm_native.Http.response) = r.status >= 200 && r.status < 300

(* Every page a sitemap lists (an index's sitemaps followed once), fetched in rounds so a sitemap
   past the total is refused before all of it is read. A page that does not answer is a finding of
   its own; the rest are checked. *)
let unanswered u why =
  Rule.at Compile_rules.check_read u
    ("The sitemap lists this page. " ^ why)
    ~fix:"Fix the page, or take it out of the sitemap."

let sitemap_site ?origin target xml =
  let children =
    if Text.contains xml "<sitemapindex" then
      List.concat_map
        (fun (r : Lfm_native.Http.response) ->
          match r.body with Ok b when ok r -> sitemap_locs b | _ -> [])
        (Fetch.get (sitemap_locs xml))
    else sitemap_locs xml
  in
  let urls =
    let seen = Hashtbl.create 64 in
    List.filter
      (fun u ->
        is_url u
        && (not (Hashtbl.mem seen u))
        &&
        (Hashtbl.replace seen u ();
         true))
      children
  in
  let rec rounds pages failed total = function
    | [] -> Ok (List.rev pages, List.rev failed)
    | rest ->
        let batch = List.filteri (fun k _ -> k < 64) rest
        and rest = List.filteri (fun k _ -> k >= 64) rest in
        let pages, failed, total =
          List.fold_left2
            (fun (pages, failed, total) u (r : Lfm_native.Http.response) ->
              match r.body with
              | Ok b when ok r -> ((u, r, b) :: pages, failed, total + String.length b)
              | Ok _ ->
                  ( pages,
                    unanswered u (Printf.sprintf "It answered HTTP %d." r.status) :: failed,
                    total )
              | Error e ->
                  (pages, unanswered u (Printf.sprintf "It did not answer: %s." e) :: failed, total))
            (pages, failed, total) batch (Fetch.get batch)
        in
        if total > Foreign.limits.total then
          Error
            [
              read_fail
                ~fix:
                  "Check a smaller sitemap: each sitemap of an index on its own, or one that lists \
                   a part of the site."
                (Printf.sprintf
                   "The pages %s lists add up to more than the 32 MiB lfm check reads (%d pages)."
                   target (List.length urls));
            ]
        else rounds pages failed total rest
  in
  match urls with
  | [] ->
      Error
        [
          read_fail ~fix:"Name a sitemap with <loc> entries, or a page." (target ^ " lists no page.");
        ]
  | _ -> (
      match rounds [] [] 0 urls with
      | Error ds -> Error ds
      | Ok ([], failed) -> Error failed
      | Ok (pages, failed) -> Ok (site_of ?origin pages, failed))

let%test "sitemaps: every loc, unescaped, CDATA unwrapped; a sitemap is told from a page" =
  sitemap_locs
    "<urlset><url><loc> https://x.dev/a?b=1&amp;c=2 \
     </loc></url><url><loc><![CDATA[https://x.dev/b]]></loc></url><url><loc></loc></url></urlset>"
  = [ "https://x.dev/a?b=1&c=2"; "https://x.dev/b" ]
  && is_sitemap "<sitemapindex><sitemap><loc>https://x.dev/s1.xml</loc></sitemap></sitemapindex>"
  && is_sitemap "<?xml version=\"1.0\"?><urlset></urlset>"
  && not (is_sitemap "<html><body><p>an &lt;urlset> explained</p></body></html>")

(* The files a verdict is given for: each page read, and each a sitemap lists that did not answer. *)
let files_of (site : Foreign.site) unread =
  List.map (fun (p : Foreign.page) -> p.file) site.pages
  @ List.filter_map
      (fun (d : Diagnostic.t) -> Option.map (fun (l : Diagnostic.location) -> l.file) d.location)
      unread

let verdicts s =
  let t = Hashtbl.create 64 in
  List.iter
    (fun (d : Diagnostic.t) ->
      match d.location with
      | Some l ->
          let e, w = Option.value ~default:(0, 0) (Hashtbl.find_opt t l.file) in
          Hashtbl.replace t l.file
            (match d.severity with Severity.Error -> (e + 1, w) | Severity.Warning -> (e, w + 1))
      | None -> ())
    s.findings;
  List.map
    (fun f ->
      let errors, warnings = Option.value ~default:(0, 0) (Hashtbl.find_opt t f) in
      { file = f; errors; warnings })
    (List.sort_uniq compare s.files)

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
            headers = [];
            cookies = [];
            body = Ok b;
          };
        ]
    | None -> Fetch.get [ target ]
  in
  let fail m = Error [ read_fail m ] in
  match page_response () with
  | [ { body = Error e; _ } ] -> fail (Printf.sprintf "%s did not answer: %s." target e)
  | [ { status; _ } ] when status < 200 || status >= 300 ->
      fail (Printf.sprintf "%s answered HTTP %d." target status)
  | [ { body = Ok xml; _ } ] when bytes = None && is_sitemap xml -> sitemap_site ?origin target xml
  | [ ({ body = Ok b; _ } as page) ] -> (
      match Href.parse page.final with
      | Error _ -> fail (target ^ " is not a URL lfm check can read.")
      | Ok _ -> Ok (site_of ?origin ~given:(bytes <> None) [ (target, page, b) ], []))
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
    { target; pages = 0; source = None; findings = ds; skipped = []; pages_seen = []; files = [] }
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
          files = [ target ];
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
    { target; pages = 0; source = None; findings = ds; skipped = []; pages_seen = []; files = [] }
  in
  if
    (not (is_url target))
    && text_target target && Sys.file_exists target
    && not (Sys.is_directory target)
  then text_file ?lang target
  else if is_url target then
    match url_site ?origin target with
    | Error ds -> fail ds
    | Ok (site, unread) -> (
        let pages = List.length site.pages in
        match source with
        | None ->
            let findings, pages_seen = Foreign.check_scored ~par ?intensity site in
            {
              target;
              pages;
              source = None;
              findings = unread @ findings;
              skipped = without_source;
              pages_seen;
              files = files_of site unread;
            }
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
                    let site, skipped =
                      unmounted built (fun (p : Foreign.page) -> output_of p.served) site
                    in
                    let pages = List.length site.pages in
                    let configs = Hashtbl.create 64 in
                    List.iter (fun (path, c) -> Hashtbl.replace configs path c) built.configs;
                    let served = Hashtbl.create 16 in
                    List.iter
                      (fun (p : Foreign.page) -> Hashtbl.replace served p.file p.served)
                      site.pages;
                    let config f =
                      Option.bind (Hashtbl.find_opt served f) (fun s ->
                          Hashtbl.find_opt configs (output_of s))
                    in
                    let findings, pages_seen = Foreign.check_scored ~par ?intensity ~config site in
                    {
                      target;
                      pages;
                      source = Some src;
                      findings = unread @ findings @ brief built;
                      skipped;
                      pages_seen;
                      files = files_of site unread;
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
                files = files_of site [];
              }
          | Some src -> (
              match Lfm_site.Discover.discover Project.fs src with
              | Error ds -> { (fail ds) with source = Some src }
              | Ok project -> (
                  match compiled ?profile:(profile_of dir) ~par project with
                  | Error ds -> { (fail ds) with source = Some src }
                  | Ok built ->
                      let site, skipped = unmounted built (fun (p : Foreign.page) -> p.file) site in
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
                        skipped;
                        pages_seen;
                        files = files_of site [];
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
    "an output folder is paired with its source: its config, what it compiles to now, and the \
     mounted pages it leaves out [budget 600ms: a compile and a check]" =
  Lfm_testkit.with_temp_dir "lfm-inspect" @@ fun dir ->
  let write rel s =
    Fs.mkdir_p (Filename.dirname (Filename.concat dir rel));
    Fs.write_atomic (Filename.concat dir rel) s
  in
  write "lfm.json"
    {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev","rules":{"perf.viewport":"off"},"mounts":{"/docs/":{"folder":"dist"}}}|};
  write "dist/index.html" "<p>made elsewhere";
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
      fresh && viewport_off && s.pages = 1
      && List.assoc_opt "1 mounted page" s.skipped <> None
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

(* A loopback server of fixed files, one request at a time, for the URL paths of lfm check. The
   files are made from the server's base URL, which is known once it listens. *)
let%fixture serve files f =
  let sock = Unix.socket Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.setsockopt sock Unix.SO_REUSEADDR true;
  Unix.bind sock (Unix.ADDR_INET (Unix.inet_addr_loopback, 0));
  Unix.listen sock 16;
  let base =
    match Unix.getsockname sock with
    | Unix.ADDR_INET (_, p) -> Printf.sprintf "http://127.0.0.1:%d" p
    | _ -> ""
  in
  let files = files base in
  let stop = Atomic.make false in
  let answer c =
    let buf = Bytes.create 8192 in
    let n = Unix.read c buf 0 (Bytes.length buf) in
    let path =
      match String.split_on_char ' ' (Bytes.sub_string buf 0 n) with _ :: p :: _ -> p | _ -> "/"
    in
    let status, kind, body =
      match List.assoc_opt path files with
      | Some (kind, body) -> ("200 OK", kind, body)
      | None -> ("404 Not Found", "text/plain", "gone")
    in
    let r =
      Printf.sprintf
        "HTTP/1.1 %s\r\nContent-Type: %s\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s"
        status kind (String.length body) body
    in
    ignore (Unix.write_substring c r 0 (String.length r))
  in
  let server =
    Domain.spawn (fun () ->
        while not (Atomic.get stop) do
          match Unix.select [ sock ] [] [] 0.02 with
          | [], _, _ -> ()
          | _ ->
              let c, _ = Unix.accept sock in
              (try answer c with Unix.Unix_error _ -> ());
              Unix.close c
        done)
  in
  Fun.protect
    ~finally:(fun () ->
      Atomic.set stop true;
      Domain.join server;
      Unix.close sock)
    (fun () -> f base)

let%test
    "a sitemap URL is its pages, checked as one site with a verdict each; a listed page that does \
     not answer is an error of its own [budget 1500ms: a served site of two pages]" =
  let page title =
    Printf.sprintf
      {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>%s</title><link rel="stylesheet" href="/s.css"></head><body><main><h1>%s</h1><p>Words on the page.</p></main></body></html>|}
      title title
  in
  serve
    (fun base ->
      [
        ( "/sitemap.xml",
          ( "application/xml",
            Printf.sprintf
              {|<?xml version="1.0"?><urlset><url><loc>%s/a/</loc></url><url><loc>%s/b/</loc></url><url><loc>%s/gone/</loc></url></urlset>|}
              base base base ) );
        ("/a/", ("text/html", page "Alpha"));
        ("/b/", ("text/html", page "Beta"));
        ("/s.css", ("text/css", "p{color:#222}"));
      ])
    (fun base ->
      let s = run (base ^ "/sitemap.xml") in
      let v = verdicts s in
      s.pages = 2
      && List.map (fun (x : verdict) -> x.file) v = [ base ^ "/a/"; base ^ "/b/"; base ^ "/gone/" ]
      && List.exists (fun (x : verdict) -> x.file = base ^ "/gone/" && x.errors = 1) v
      && List.exists
           (fun (d : Diagnostic.t) ->
             Rule_id.to_string d.rule = "check.read" && Text.contains d.message "HTTP 404")
           s.findings)

let%test
    "a folder of more than 512 pages is read: the bytes bound a read, not the page count [budget \
     600ms: 520 files written and read]" =
  Lfm_testkit.with_temp_dir "lfm-many" @@ fun dir ->
  for k = 0 to 519 do
    Fs.write_atomic (Filename.concat dir (Printf.sprintf "p%d/index.html" k)) "<p>x</p>"
  done;
  match Foreign.folder dir with Ok site -> List.length site.pages = 520 | Error _ -> false
