(* lfm compile, end to end (section 7): each target discovered, targets in one site merged into one
   run, the site locked, compiled, published when it has no errors, and its image cache swept after a
   full build. *)
open Lfm_base
open Lfm_site

type brief = {
  path : string;
  phase : Brief.phase;
  in_site : bool;
  stores_only : bool;
  empty : bool;
  progress : string;
  data : Lfm_base.Json.t;
}
(** A page’s part of the report. The parsed concept and research stay in the compiler. *)

type file = { name : string; bytes : int; sha256 : string }

type summary = {
  pages : int;
  deliverables : Build.deliverable list;
  findings : Diagnostic.t list;
  published : string list;
  encoded : int;
  encode_seconds : float;
  hinted : int;
  sized : int;
  critical : int;
  tagged : int;
  feeds : int;
  briefs : brief list;
  pages_seen : Lfm_check.Site.page list;
  scored : Build.scored list;
  files : (string * file list) list;
}

let no_work =
  {
    pages = 0;
    deliverables = [];
    findings = [];
    published = [];
    encoded = 0;
    encode_seconds = 0.;
    hinted = 0;
    sized = 0;
    critical = 0;
    tagged = 0;
    feeds = 0;
    briefs = [];
    pages_seen = [];
    scored = [];
    files = [];
  }

let add a b =
  {
    pages = a.pages + b.pages;
    deliverables = a.deliverables @ b.deliverables;
    findings = a.findings @ b.findings;
    published = a.published @ b.published;
    encoded = a.encoded + b.encoded;
    encode_seconds = a.encode_seconds +. b.encode_seconds;
    hinted = a.hinted + b.hinted;
    sized = a.sized + b.sized;
    critical = a.critical + b.critical;
    tagged = a.tagged + b.tagged;
    feeds = a.feeds + b.feeds;
    briefs = a.briefs @ b.briefs;
    pages_seen = a.pages_seen @ b.pages_seen;
    scored = a.scored @ b.scored;
    files = a.files @ b.files;
  }

(* Two targets in one site would compile it twice: each site, or standalone page, runs once, with the
   union of the targets' scopes. Order follows the first mention. *)
let projects targets =
  let merge (p : Discover.page) (q : Discover.page) =
    let products =
      if p.products = [] || q.products = [] then []
      else List.sort_uniq compare (p.products @ q.products)
    in
    { p with products }
  in
  (* A target in a site already listed widens that entry's scope; a standalone page merges
     product IDs too; any other is a new entry. Built newest first, returned in mention order. *)
  let add acc target =
    match Prof.stage "discover" (fun () -> Discover.discover Project.fs target) with
    | Ok (Site more)
      when List.exists (function Ok (Discover.Site s) -> s.root = more.root | _ -> false) acc ->
        List.map
          (function
            | Ok (Discover.Site ({ root; scope; _ } as s)) when root = more.root ->
                let pages =
                  List.map
                    (fun (p : Discover.page) ->
                      if not (List.mem p.path more.scope) then p
                      else
                        let q = List.find (fun (q : Discover.page) -> q.path = p.path) more.pages in
                        if List.mem p.path scope then merge p q else q)
                    s.pages
                in
                Ok
                  (Discover.Site
                     { s with pages; scope = List.sort_uniq compare (scope @ more.scope) })
            | other -> other)
          acc
    | Ok (Standalone p)
      when List.exists (function Ok (Discover.Standalone q) -> q.dir = p.dir | _ -> false) acc ->
        List.map
          (function
            | Ok (Discover.Standalone q) when q.dir = p.dir -> Ok (Discover.Standalone (merge p q))
            | other -> other)
          acc
    | r -> r :: acc
  in
  List.rev (List.fold_left add [] targets)

let root_of = function Discover.Site { root; _ } -> root | Discover.Standalone p -> p.dir

(* Dev can leave the last swap in place while all three sets of files agree.
   A failed or partial publication never answers another run. *)
let swaps = Stage.create ()

let same_files (a, b, c) (x, y, z) =
  let same (a : Output.t) (b : Output.t) =
    a.path = b.path
    &&
    match (a.body, b.body) with
    | Link f, Link g ->
        f.src = g.src (* Immutable. The swap itself changes its link count and ctime. *)
    | l, r -> compare l r = 0
  in
  List.equal same a x && List.equal same b y && List.equal same c z

let brief (b : Brief.page) =
  let progress =
    if b.phase <> Brief.Research then ""
    else
      let module R = Lfm_research.Research in
      let r = b.research in
      (* A named shortfall halves the minimums, never lower. *)
      let need n = if r.shortfalls = [] then n else (n + 1) / 2 in
      Printf.sprintf "research %d/%d voices \xc2\xb7 %d/%d platforms \xc2\xb7 %d/%d peers%s"
        r.voices (need R.min_voices) (List.length r.platforms) (need R.min_platforms) r.peers
        (need R.min_peers)
        (if r.shortfalls = [] then "" else " (shortfall named: half the minimums)")
  in
  {
    path = b.path;
    phase = b.phase;
    in_site = b.in_site;
    stores_only = b.stores_only;
    empty = Lfm_research.Research_check.empty b.research;
    progress;
    data = Brief.to_json b;
  }

(* The compile itself, for a caller that holds the site's lock. *)
(* Every file of a published output folder with its size and SHA-256, read from the folder itself:
   what deploys, whichever compile wrote it. Its caller holds the folder still (the site's lock, or
   dev between its compiles). *)
let files_of ~par dir =
  Lfm_par.map ~light:true par
    (fun name ->
      let bytes = Option.value ~default:"" (Fs.read (Filename.concat dir name)) in
      { name; bytes = String.length bytes; sha256 = Digestif.SHA256.(to_hex (digest_string bytes)) })
    (Fs.files_under dir)

let held ?(publish = true) ?(manifest = false) ?schedule ?preview ?profile ~par project =
  let root = root_of project in
  (* Listing images are kept beside the page images, by their content (design 6.6). *)
  let r, listing =
    Listing_cache.at (Filename.concat root ".lfm/listing") (fun () ->
        Build.compile ?schedule ?preview ?profile ~par project)
  in
  Option.iter Schedule.check schedule;
  Prof.count "files probed or hashed" r.images.read;
  let summary =
    {
      pages = r.pages;
      deliverables = r.deliverables;
      findings = r.findings;
      published = [];
      encoded = r.images.encoded;
      encode_seconds = r.images.seconds;
      hinted = r.hinted;
      sized = r.sized;
      critical = r.critical;
      tagged = r.tagged;
      feeds = r.feeds;
      briefs = List.map brief r.briefs;
      pages_seen = r.pages_seen;
      scored = r.scored;
      files = [];
    }
  in
  let listed dir = if manifest then [ (dir, files_of ~par dir) ] else [] in
  if (not publish) || List.exists (fun (d : Diagnostic.t) -> d.severity = Severity.Error) r.findings
  then summary
  else
    let dir = Build.output_dir ?profile project in
    (* A profile's build is one artifact beside the site's own: it keeps what the plain build keeps
       (image and listing caches, the updated record) as the plain build left them. *)
    let own = profile = None in
    let live = Option.is_some preview && not r.partial in
    let files = (r.outputs, r.distribution, r.previews) in
    match if live then Stage.find ~equal:same_files swaps dir files else None with
    | Some published ->
        (* A live swap hit certifies an unchanged, fully published generation. *)
        Listing_cache.sweep listing;
        { summary with published; files = listed dir }
    | None -> (
        match
          Prof.stage "publish" (fun () ->
              Publish.publish ~par ~keep_rest:r.partial
                ~spare:(Filename.concat root (Build.named ?profile ".lfm/output"))
                ~dir r.outputs)
        with
        | Ok warnings ->
            (* The reminder's record moves only with what was published. *)
            if own then Updated.save root r.dated;
            (* After a full build, the cache keeps only what this site uses (6.3). *)
            if own && not r.partial then Media.sweep ~cache:r.images.cache ~used:r.images.used;
            (* Store packages (6.6), published the same way beside the output; a folder left from an
           earlier build is brought up to date too, emptied when nothing sells in shops now. *)
            let shelf = Build.distribution_dir ?profile project in
            let shelf_published, shelf_warnings =
              if r.distribution = [] && not (Sys.file_exists shelf) then ([], [])
              else
                match Publish.publish ~par ~keep_rest:r.partial ~dir:shelf r.distribution with
                | Ok w -> ([ shelf ], w)
                | Error (Publish.Changed f | Publish.Failed f) ->
                    ([], [ Printf.sprintf "The store packages were not written: %s." f ])
            in
            (* Previews for lfm dev, in the project's own state folder: never deployed. *)
            let previews = Build.preview_dir ?profile project in
            let preview_warnings =
              if r.previews = [] && not (Sys.file_exists previews) then []
              else
                match Publish.publish ~par ~keep_rest:r.partial ~dir:previews r.previews with
                | Ok w -> w
                | Error (Publish.Changed f | Publish.Failed f) ->
                    [ Printf.sprintf "The previews were not written: %s." f ]
            in
            let warnings = warnings @ shelf_warnings @ preview_warnings in
            if own && (not r.partial) && warnings = [] then Listing_cache.sweep listing;
            let published = dir :: shelf_published in
            if live && warnings = [] then
              ignore
                (Stage.compute swaps dir files (fun () ->
                     List.iter (fun path -> ignore (Fs.identity path)) [ dir; shelf; previews ];
                     published));
            {
              summary with
              published;
              files = listed dir;
              findings =
                summary.findings
                @ List.map
                    (fun w ->
                      Rule.report Compile_rules.leftover w
                        ~fix:"Remove it by hand; the next compile also tries again.")
                    warnings;
            }
        | Error failure ->
            let message, fix =
              match failure with
              | Publish.Changed file ->
                  ( Printf.sprintf "%s changed while lfm compiled; the output is the last good one."
                      file,
                    "Compile again: it ships what the checks then read." )
              | Publish.Failed e ->
                  ("Could not write the output: " ^ e, "Check that the folder is writable.")
            in
            {
              summary with
              findings = summary.findings @ [ Rule.report Compile_rules.failed message ~fix ];
            })

(* A lock that could not be taken, as the finding lfm compile reports. *)
let locked_out failure =
  let message, fix =
    match failure with
    | Lock.Busy m -> (m, "Wait for that compile to finish, or stop it, then run lfm again.")
    | Lock.Cannot_open m -> (m, "Check that the site's .lfm/ folder can be written.")
  in
  { no_work with findings = [ Rule.report Compile_rules.failed message ~fix ] }

let one ?manifest ?profile ~par ~on_wait project =
  match
    Lock.with_lock ~root:(root_of project) ~on_wait (fun () -> held ?manifest ?profile ~par project)
  with
  | Ok s -> s
  | Error failure -> locked_out failure

(* Dev owns the lock. Refuse to publish through it for any other root. *)
let scoped ?manifest ~par ~root targets =
  match projects targets with
  | [ Ok project ] when root_of project = root -> held ?manifest ~par project
  | [ Error findings ] -> { no_work with findings }
  | _ ->
      {
        no_work with
        findings =
          [
            Rule.at Site_rules.structure root "These targets no longer belong to the same project."
              ~fix:"Check the folders and compile again.";
          ];
      }

(* ── The next step (section 7): errors first, then the earliest phase a page is in, then warnings,
   then deploying. Warnings on a page without research or a concept are the wrong work. ── *)

type next = { phase : string; skill : string option; pages : string list; text : string }

let rank = function Brief.Research -> 0 | Design -> 1 | Implementation -> 2 | Built -> 3

(* A deliverable still being made: a book being written, a listing still to write. *)
let book_step (s : summary) =
  List.find_opt (fun (d : Build.deliverable) -> d.step <> None) s.deliverables

(* The brief checks every planned product, including folders with no build yet.
   The products actually built must also be ready without a sales page. *)
let optional_page (s : summary) (b : brief) =
  let own = List.filter (fun (d : Build.deliverable) -> d.page = b.path) s.deliverables in
  if
    b.stores_only && own <> []
    && List.for_all
         (fun (d : Build.deliverable) -> d.stores && d.step = None && d.folder <> None)
         own
  then Some own
  else None

let unfinished (s : summary) =
  List.fold_left
    (fun acc (b : brief) ->
      if b.phase = Brief.Built || optional_page s b <> None then acc
      else
        match acc with Some (b' : brief) when rank b'.phase <= rank b.phase -> acc | _ -> Some b)
    None s.briefs

(* The products built for shops whose page is optional and not built. *)
let shelved (s : summary) =
  List.concat_map
    (fun (b : brief) ->
      if b.phase = Brief.Built then [] else Option.value (optional_page s b) ~default:[])
    s.briefs

let pending (s : summary) =
  match book_step s with
  | Some d -> Some (`Deliverable (Lfm_deliver.Kind.name d.kind))
  | None -> Option.map (fun b -> `Page b) (unfinished s)

let next (s : summary) =
  let errors =
    List.length (List.filter (fun (d : Diagnostic.t) -> d.severity = Severity.Error) s.findings)
  in
  let warnings = List.length s.findings - errors in
  let earliest = unfinished s in
  (* A standalone page, or a site's only page, is the page; in a site the pages are named. *)
  let named phase =
    let paths =
      List.filter_map (fun (b : brief) -> if b.phase = phase then Some b.path else None) s.briefs
    in
    let who =
      if List.length s.briefs <= 1 then ""
      else
        let name p = if p = "/" then "home" else String.sub p 1 (String.length p - 1) in
        String.concat ", " (List.map name (List.filteri (fun i _ -> i < 3) paths))
        ^ (if List.length paths > 3 then Printf.sprintf " and %d more" (List.length paths - 3)
           else "")
        ^ ": "
    in
    (paths, who)
  in
  let step phase skill text =
    let paths, who = named phase in
    {
      phase = Brief.phase_name phase;
      skill = Some skill;
      pages = paths;
      text = who ^ text ^ " (" ^ skill ^ ")";
    }
  in
  if errors > 0 then
    {
      phase = "fix";
      skill = None;
      pages = [];
      text = "fix the first error above and compile again";
    }
  else
    (* A book in progress comes before the page: a book sold in stores needs no page, and its plan
       already stands on research (spec/book.md §4). *)
    match (book_step s, earliest, shelved s) with
    | Some d, _, _ ->
        let kind = Lfm_deliver.Kind.name d.kind in
        {
          phase = kind;
          skill = Some ("lfm-" ^ kind);
          pages = [];
          text = Option.get d.step ^ " (lfm-" ^ kind ^ ")";
        }
    | None, None, (_ :: _ as built) ->
        (* Every product is built for its shops: what is left is the owner's, and the page. *)
        let folders =
          List.sort_uniq compare
            (List.filter_map
               (fun (d : Build.deliverable) ->
                 Option.map (Fs.relative ~base:(Sys.getcwd ())) d.folder)
               built)
        in
        let opened =
          List.length
            (List.filter
               (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "concept.open")
               s.findings)
        in
        let owner =
          List.concat_map (fun (d : Build.deliverable) -> d.owner) built
          @
          if opened = 0 then []
          else
            [
              Printf.sprintf "%d open question%s in concept.md (concept.open)" opened
                (if opened = 1 then "" else "s");
            ]
        in
        let what =
          match
            List.sort_uniq compare
              (List.map (fun (d : Build.deliverable) -> Lfm_deliver.Kind.name d.kind) built)
          with
          | [ k ] -> "the " ^ k ^ " is"
          | ks -> "the " ^ String.concat " and " ks ^ " are"
        in
        {
          phase = "owner";
          skill = None;
          pages = [];
          text =
            (let papers =
               List.for_all (fun (d : Build.deliverable) -> d.kind = Lfm_deliver.Kind.Paper) built
             in
             let rest =
               if owner <> [] then "; left for the owner: " ^ String.concat "; " owner
               else if papers then "; plan one with concept.md when you publish it (lfm-design)"
               else "; plan one with concept.md when you sell on it (lfm-design)"
             in
             (* A paper sells to no one: it is built, and a page leading to it comes when the
                owner publishes it. *)
             if papers then
               Printf.sprintf
                 "%s built: its PDF, HTML version and references in %s. A page that leads to it is \
                  optional%s"
                 what (String.concat ", " folders) rest
             else
               Printf.sprintf
                 "%s built for the shops: files and store guides in %s. A sales page is optional \
                  while it sells there%s"
                 what (String.concat ", " folders) rest);
        }
    | None, _, _ -> (
        match earliest with
        | Some ({ phase = Brief.Research; _ } as b) ->
            step Brief.Research "lfm-research"
              (if b.empty then
                 if b.in_site then
                   "collect real buyer voices and competitor pages into research/, what every page \
                    shares into the site's _research/"
                 else "collect real buyer voices and competitor pages into research/"
               else "complete the research: resolve its findings above")
        | Some { phase = Brief.Design; _ } ->
            step Brief.Design "lfm-design" "write concept.md from the research"
        | Some { phase = Brief.Implementation; _ } ->
            step Brief.Implementation "lfm-implementation"
              "replace the starter page with the page concept.md describes"
        | _ when warnings > 0 ->
            {
              phase = "fix";
              skill = None;
              pages = [];
              text = "resolve the warnings; a page is done at 0 errors and 0 warnings";
            }
        | _ when s.pages = 0 && s.deliverables <> [] ->
            {
              phase = "compile";
              skill = None;
              pages = [];
              text = "run lfm compile to check the whole project before deploying";
            }
        | _ when s.published = [] ->
            {
              phase = "init";
              skill = None;
              pages = [];
              text =
                "nothing was published: create a page with lfm init <folder>, then compile again";
            }
        | _ ->
            {
              phase = "deploy";
              skill = None;
              pages = [];
              text =
                "deploy "
                ^ String.concat ", "
                    (List.map (fun p -> Fs.relative ~base:(Sys.getcwd ()) p) s.published);
            })

(* Where the research of the first page still in the research phase stands, against its minimums:
   "research 42/60 voices · 4/5 platforms · 8/12 peers". *)
let progress (s : summary) =
  match List.find_opt (fun (b : brief) -> b.phase = Brief.Research) s.briefs with
  | None -> ""
  | Some b ->
      let who =
        if List.length s.briefs <= 1 then ""
        else (if b.path = "/" then "home" else String.sub b.path 1 (String.length b.path - 1)) ^ " "
      in
      who ^ b.progress

let next_json n =
  `Assoc
    ([ ("phase", `String n.phase); ("do", `String n.text) ]
    @ (match n.skill with Some s -> [ ("skill", `String s) ] | None -> [])
    @ if n.pages = [] then [] else [ ("pages", `List (List.map (fun p -> `String p) n.pages)) ])

let targets ?(par = Lfm_par.sequential) ?manifest ?profile ?(on_wait = ignore)
    ?(around = fun _ run -> run ()) targets =
  List.fold_left
    (fun acc p ->
      add acc
        (match p with
        | Ok project -> around project (fun () -> one ?manifest ?profile ~par ~on_wait project)
        | Error ds -> { no_work with findings = ds }))
    no_work (projects targets)

let%fixture site_with pages f =
  Lfm_testkit.with_temp_dir "lfm-compile" @@ fun root ->
  let w rel s = Fs.write_atomic (Filename.concat root rel) s in
  w "lfm-root.json" {|{"url":"https://c.dev","language":"en","description":"A test site."}|};
  List.iter
    (fun d ->
      w (d ^ "/lfm.json") (Printf.sprintf {|{"title":"%s"}|} d);
      w (d ^ "/page.html")
        {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>T</h1><p>x</p></main></body></html>|})
    pages;
  f root

let%test "targets in one site merge into one run; a page named twice runs once" =
  site_with [ "a"; "b"; "c" ] @@ fun root ->
  let scopes =
    List.map
      (function Ok (Discover.Site { scope; _ }) -> scope | _ -> [])
      (projects [ Filename.concat root "a"; Filename.concat root "b"; Filename.concat root "a" ])
  in
  scopes = [ [ "/a"; "/b" ] ]

let%test "the same standalone page named twice runs once" =
  Lfm_testkit.with_temp_dir "lfm-compile" @@ fun d ->
  Fs.write_atomic (Filename.concat d "lfm.json") "{}";
  List.length (projects [ d; d ^ "/"; d ]) = 1

let%test "another page's CSS cannot fail a page target [budget 600ms: scoped and whole builds]" =
  site_with [ "a"; "b" ] @@ fun root ->
  Fs.write_atomic (Filename.concat root "b/page.css") "body { color: {{ page.missing_css }}; }";
  let scoped = targets [ Filename.concat root "a" ] in
  let whole = targets [ root ] in
  scoped.pages = 1 && scoped.published <> [] && whole.published = []
  && List.exists (fun (d : Diagnostic.t) -> Text.contains d.message "missing_css") whole.findings

let%test "a compile publishes a clean site [budget 400ms: a whole compile]" =
  site_with [ "a"; "b" ] @@ fun root ->
  let s = targets [ root ] in
  s.pages = 2
  && (not (List.exists (fun (d : Diagnostic.t) -> d.severity = Severity.Error) s.findings))
  && List.length s.published = 1
  && Sys.file_exists (Filename.concat (List.hd s.published) "a/index.html")

let%test
    "the deployment manifest: every published file with its size and SHA-256, only when asked \
     [budget 400ms: two compiles]" =
  site_with [ "a" ] @@ fun root ->
  let plain = targets [ root ] and listed = targets ~manifest:true [ root ] in
  match listed.files with
  | [ (dir, files) ] ->
      plain.files = []
      && dir = List.hd listed.published
      && List.map (fun (f : file) -> f.name) files = Fs.files_under dir
      && List.mem "a/index.html" (List.map (fun (f : file) -> f.name) files)
      && List.for_all
           (fun (f : file) ->
             let b = Fs.read_exn (Filename.concat dir f.name) in
             f.bytes = String.length b && f.sha256 = Digestif.SHA256.(to_hex (digest_string b)))
           files
  | _ -> false

let%test
    "a page's updated is its sitemap lastmod and page.updated; its JSON-LD must agree, and a later \
     change to its words is a reminder [budget 600ms: three compiles]" =
  site_with [ "a"; "b" ] @@ fun root ->
  let w rel s = Fs.write_atomic (Filename.concat root rel) s in
  let page modified words =
    w "a/lfm.json"
      (Printf.sprintf
         {|{"title":"a","updated":"2026-01-02","jsonld":{"@context":"https://schema.org","@type":"WebPage","dateModified":"%s"}}|}
         modified);
    w "a/page.html"
      (Printf.sprintf
         {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>T</h1><p>%s</p><p>Updated <time>{{ page.updated }}</time></p></main></body></html>|}
         words)
  in
  page "{{ page.updated }}" "Old words.";
  let dates (s : summary) =
    List.filter_map
      (fun (d : Diagnostic.t) ->
        match Rule_id.to_string d.rule with
        | ("seo.updated" | "seo.lastmod") as r -> Some r
        | _ -> None)
      s.findings
  in
  let first = targets [ root ] in
  let out rel = Fs.read_exn (Filename.concat root ("_output/" ^ rel)) in
  let sitemap = out "sitemap.xml" and html = out "a/index.html" in
  page "{{ page.updated }}" "New words.";
  let changed = targets [ root ] in
  page "2025-05-05" "New words.";
  let disagrees = targets [ root ] in
  dates first = []
  && Text.contains sitemap "<loc>https://c.dev/a/</loc><lastmod>2026-01-02</lastmod>"
  && Text.contains sitemap "<loc>https://c.dev/b/</loc></url>"
  && Text.contains html {|"dateModified":"2026-01-02"|}
  && Text.contains html "<time>2026-01-02</time>"
  && dates changed = [ "seo.updated" ]
  && dates disagrees = [ "seo.updated"; "seo.lastmod" ]
  && Text.contains (Fs.read_exn (Filename.concat root ".lfm/updated")) "/a\t2026-01-02\t"

let%test
    "pages sharing a translationKey link each other with hreflang and x-default, and list each \
     other in page.translations [budget 500ms: two compiles]" =
  site_with [ "en"; "de" ] @@ fun root ->
  let w rel s = Fs.write_atomic (Filename.concat root rel) s in
  let page dir lang extra =
    w (dir ^ "/lfm.json")
      (Printf.sprintf {|{"title":"%s","language":"%s","translationKey":"home"}|} dir lang);
    w (dir ^ "/page.html")
      (Printf.sprintf
         {|<!doctype html><html lang="{{ page.language }}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}">%s</head><body><main><h1>T</h1><nav>{%% for t in page.translations %%}<a href="{{ t.path }}" hreflang="{{ t.language }}">{{ t.title }}</a>{%% endfor %%}</nav></main></body></html>|}
         extra)
  in
  page "en" "en" "";
  page "de" "de" "";
  let hreflang (s : summary) =
    List.filter_map
      (fun (d : Diagnostic.t) ->
        if Rule_id.to_string d.rule = "seo.hreflang" then Some d.message else None)
      s.findings
  in
  let first = targets [ root ] in
  let de = Fs.read_exn (Filename.concat root "_output/de/index.html") in
  page "de" "de" {|<link rel="alternate" hreflang="fr" href="https://c.dev/fr/">|};
  let handwritten = targets [ root ] in
  hreflang first = []
  && Text.contains de
       {|<link rel=alternate hreflang=de href=https://c.dev/de/><link rel=alternate hreflang=en href=https://c.dev/en/><link rel=alternate hreflang=x-default href=https://c.dev/en/>|}
  && Text.contains de {|<a href=/de/ hreflang=de>de</a><a href=/en/ hreflang=en>en</a>|}
  && List.mem
       "A handwritten hreflang link is in the template, beside the ones lfm writes from \
        translationKey."
       (hreflang handwritten)

let%test
    "a raw block ships byte for byte beside compacted markup, and the checks read what is in it \
     [budget 400ms: a compile]" =
  site_with [ "a" ] @@ fun root ->
  let badge =
    {|<a href="https://t.dev/b"  title='Featured'><img src="https://t.dev/b.svg" width="120" height="40"></a>|}
  in
  Fs.write_atomic (Filename.concat root "a/lfm.json") {|{"title":"a","badge":"https://t.dev/b"}|};
  Fs.write_atomic
    (Filename.concat root "a/page.html")
    ({|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1 class="t">T</h1>
{% raw %}|}
   ^ badge ^ {|{% endraw %}</main></body></html>|});
  let s = targets [ Filename.concat root "a" ] in
  let out = Fs.read_exn (Filename.concat root "_output/a/index.html") in
  Text.contains out badge && Text.contains out "<h1 class=t>"
  && List.exists
       (fun (d : Diagnostic.t) ->
         Rule_id.to_string d.rule = "a11y.images"
         && match d.location with Some { at = Some p; _ } -> p.line = 2 | _ -> false)
       s.findings

let%test
    "linkParams tags each matching link with the page's values before the checks, leaves a raw \
     region and a parameter already there, and refuses a prefix that is not an https URL [budget \
     600ms: two compiles]" =
  site_with [ "a" ] @@ fun root ->
  let w rel s = Fs.write_atomic (Filename.concat root rel) s in
  let root_config params =
    w "lfm-root.json"
      (Printf.sprintf
         {|{"url":"https://c.dev","language":"en","description":"A test site.","badge":"https://buy.dev/z","linkParams":%s}|}
         params)
  in
  root_config {|{"https://buy.dev/":{"src":"{{ page.path }}","utm_medium":"site"}}|};
  w "a/lfm.json" {|{"title":"a","buy":"https://buy.dev/x#pay","mail":"https://buy.dev/y?src=mail"}|};
  w "a/page.html"
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>T</h1><p><a href="{{ page.buy }}">Buy</a> <a href="{{ page.mail }}">Mail</a> {% raw %}<a href="https://buy.dev/z">Raw</a>{% endraw %}</p></main></body></html>|};
  let s = targets [ root ] in
  let out = Fs.read_exn (Filename.concat root "_output/a/index.html") in
  root_config {|{"buy.dev":{"src":"x"}}|};
  let bad = targets [ root ] in
  List.for_all (fun (d : Diagnostic.t) -> d.severity <> Severity.Error) s.findings
  && s.tagged = 2
  && Text.contains out {|href="https://buy.dev/x?src=/a/&amp;utm_medium=site#pay"|}
  && Text.contains out {|href="https://buy.dev/y?src=mail&amp;utm_medium=site"|}
  && Text.contains out {|<a href="https://buy.dev/z">Raw</a>|}
  && List.exists
       (fun (d : Diagnostic.t) ->
         Rule_id.to_string d.rule = "config.invalid" && Text.contains d.message "linkParams key")
       bad.findings

let%test
    "mounts ship a folder as it is, its pages linked and in the sitemap; a route's links pass and \
     its sitemap joins robots.txt; a page inside a mount is refused [budget 600ms: three compiles]"
    =
  site_with [ "a" ] @@ fun root ->
  Lfm_testkit.with_temp_dir "lfm-mount" @@ fun dist ->
  let w rel s = Fs.write_atomic (Filename.concat root rel) s in
  let guide = {|<!doctype html><title>Guide</title><p>made elsewhere|} in
  Fs.write_atomic (Filename.concat dist "guide/index.html") guide;
  Fs.write_atomic (Filename.concat dist "draft.html") {|<meta name="robots" content="noindex">|};
  Fs.write_atomic (Filename.concat dist "app.js") "x";
  let root_config mounts =
    w "lfm-root.json"
      (Printf.sprintf
         {|{"url":"https://c.dev","language":"en","description":"A test site.","mounts":%s}|} mounts)
  in
  root_config
    (Printf.sprintf {|{"/docs/":{"folder":%S},"/app/":{"sitemap":"/app/sitemap.xml"}}|} dist);
  let page links =
    w "a/page.html"
      ({|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>T</h1><p><a href="/docs/guide/">Guide</a> <a href="/app/login">App</a> |}
     ^ links ^ {|</p></main></body></html>|})
  in
  page "";
  let clean = targets [ root ] in
  page {|<a href="/docs/gone/">Gone</a>|};
  let s = targets [ root ] in
  let out rel = Fs.read (Filename.concat root ("_output/" ^ rel)) in
  let sitemap = Option.value ~default:"" (out "sitemap.xml") in
  let robots = Option.value ~default:"" (out "robots.txt") in
  let unknown =
    List.filter_map
      (fun (d : Diagnostic.t) ->
        if Rule_id.to_string d.rule = "links.unknown" then Some d.message else None)
      s.findings
  in
  root_config (Printf.sprintf {|{"/a/":{"folder":%S}}|} dist);
  let inside = targets [ root ] in
  List.for_all (fun (d : Diagnostic.t) -> d.severity <> Severity.Error) clean.findings
  && unknown = [ "/docs/gone/ is under a mount, and its folder has no file there." ]
  && out "docs/guide/index.html" = Some guide
  && out "docs/app.js" = Some "x"
  && Text.contains sitemap "<loc>https://c.dev/docs/guide/</loc>"
  && (not (Text.contains sitemap "draft"))
  && Text.contains robots "Sitemap: https://c.dev/app/sitemap.xml"
  && List.exists
       (fun (d : Diagnostic.t) ->
         Rule_id.to_string d.rule = "config.invalid" && Text.contains d.message "inside the mount")
       inside.findings

let%test
    "feed writes an Atom feed of the page's children and links it from its head; a child without \
     updated is refused [budget 600ms: two compiles]" =
  site_with [ "blog/index"; "blog/a"; "blog/b" ] @@ fun root ->
  let w rel s = Fs.write_atomic (Filename.concat root rel) s in
  w "blog/index/lfm.json" {|{"title":"Blog","feed":true}|};
  w "blog/a/lfm.json" {|{"title":"First","updated":"2026-01-02"}|};
  w "blog/b/lfm.json" {|{"title":"Second","description":"The second post.","updated":"2026-02-03"}|};
  let s = targets [ root ] in
  let out rel = Option.value ~default:"" (Fs.read (Filename.concat root ("_output/" ^ rel))) in
  let feed = out "blog/feed.xml" and page = out "blog/index.html" in
  w "blog/b/lfm.json" {|{"title":"Second"}|};
  let bad = targets [ root ] in
  List.for_all (fun (d : Diagnostic.t) -> d.severity <> Severity.Error) s.findings
  && s.feeds = 1
  && Text.contains page {|type=application/atom+xml title=Blog href=https://c.dev/blog/feed.xml>|}
  && Text.contains feed "<summary>The second post.</summary>"
  && (match (Text.find feed "/blog/b/", Text.find feed "/blog/a/") with
    | Some b, Some a -> b < a
    | _ -> false)
  && List.exists
       (fun (d : Diagnostic.t) ->
         Rule_id.to_string d.rule = "config.invalid"
         && Text.contains d.message "in the feed of /blog/")
       bad.findings

let%test "a symlink into lfm's output is refused like a path into it [budget 400ms: a compile]" =
  site_with [ "a" ] @@ fun root ->
  Fs.write_atomic (Filename.concat root "_output/_assets/x.png") "x";
  Unix.symlink (Filename.concat root "_output") (Filename.concat root "a/out");
  Fs.write_atomic
    (Filename.concat root "a/page.html")
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><img src="out/_assets/x.png" alt="x"></body></html>|};
  let s = targets [ Filename.concat root "a" ] in
  List.exists
    (fun (d : Diagnostic.t) -> Text.contains d.message "into lfm's own output or cache")
    s.findings

let%test
    "an unreadable linked file is a finding at its reference, not a crash [budget 400ms: a compile]"
    =
  site_with [ "a" ] @@ fun root ->
  let pdf = Filename.concat root "a/brochure.pdf" in
  Fs.write_atomic pdf "%PDF";
  Unix.chmod pdf 0;
  Fs.write_atomic
    (Filename.concat root "a/page.html")
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><a href="brochure.pdf">B</a></body></html>|};
  let s = targets [ Filename.concat root "a" ] in
  Unix.chmod pdf 0o644;
  List.exists (fun (d : Diagnostic.t) -> Text.contains d.message "cannot be read") s.findings

let%test
    "a page moves through research, design and implementation, then compiles to deploy [budget \
     1500ms: four compiles]" =
  Lfm_testkit.with_temp_dir "lfm-phases" @@ fun d ->
  let dir = Filename.concat d "brew" in
  (match Init.plan ~site:false dir with Ok p -> ignore (Init.apply p) | Error _ -> ());
  let w rel s = Fs.write_atomic (Filename.concat dir rel) s in
  let phase () = (next (targets [ dir ])).phase in
  let fresh = phase () in
  (* Half the minimums, the most a named shortfall lowers them to: 30 voices on 3 platforms, 6
     peers. *)
  let platforms = [| "Reddit (r/espresso)"; "YouTube"; "Home-Barista" |] in
  w "research/human-voices.md"
    ("# Human voices: Brew\n\n\
      ## Batch 2026-10-17 \xc2\xb7 from zero \xc2\xb7 queries: \"espresso log\" \xc2\xb7 \
      unreachable: none \xc2\xb7 shortfall: a niche with few public voices\n\n"
    ^ String.concat ""
        (List.init 30 (fun i ->
             Printf.sprintf
               "### V%03d \xc2\xb7 %s \xc2\xb7 buyer \xc2\xb7 posted 2026-%02d-%02d \xc2\xb7 \
                fetched 2026-10-17 \xc2\xb7 via fetch\n\
                > Shot %d went sour again, so I log every one.\n\
                <https://www.reddit.com/r/espresso/comments/b%d/>\n\n"
               (i + 1)
               platforms.(i mod 3)
               (1 + (i mod 9))
               (1 + (i mod 27))
               (i + 1) (i + 1))));
  let peer i =
    Printf.sprintf
      "### P%03d \xc2\xb7 Shot app %d \xc2\xb7 https://www.shotlog%d.app/ \xc2\xb7 fetched \
       2026-10-17 \xc2\xb7 via browser\n"
      i i i
    ^ String.concat "" (List.map (fun f -> "- " ^ f ^ ": none\n") Lfm_research.Research.peer_fields)
    ^ "\n"
  in
  w "research/competitor-analysis.md"
    ("# Competitor analysis: Brew\n\n## Batch 2026-10-17 \xc2\xb7 from zero\n\n"
    ^ String.concat "" (List.init 6 (fun i -> peer (i + 1)))
    ^ "### Grid after this batch\n\n| Column | Value | Peers |\n| --- | --- | --- |\n"
    ^ String.concat ""
        (List.map (fun f -> "| " ^ f ^ " | none | 6 |\n") Lfm_research.Research.peer_fields)
    ^ "\n### Baseline\n\nNone shown.\n\n### Gaps\n\n- everything\n");
  let researched = phase () in
  w "concept.md" "# Concept: Brew\n";
  let designed = phase () in
  w "page.html"
    (Text.replace_all Init.page_html ~sub:"<p>{{ page.description }}</p>"
       ~by:"<p>Log every shot.</p>");
  let built = phase () in
  fresh = "research" && researched = "design" && designed = "implementation" && built <> "research"
  && built <> "design" && built <> "implementation"

(* The Lighthouse line (6.4): the four scores of one page; for several, each category's lowest and
   the page with the lowest of them. *)
let lighthouse_line (seen : Lfm_check.Site.page list) =
  let pages = List.map (fun (p : Lfm_check.Site.page) -> (p.name, p.scores)) seen in
  let module L = Lfm_check.Lighthouse in
  let cats =
    [
      ("performance", fun (s : L.scores) -> s.performance);
      ("accessibility", fun (s : L.scores) -> s.accessibility);
      ("best practices", fun (s : L.scores) -> s.best_practices);
      ("seo", fun (s : L.scores) -> s.seo);
    ]
  in
  let lowest get =
    List.fold_left
      (fun acc (page, s) ->
        match (get s, acc) with
        | Some v, Some (w, _) when v >= w -> acc
        | Some v, _ -> Some (v, page)
        | None, _ -> acc)
      None pages
  in
  let mins = List.map (fun (n, get) -> (n, lowest get)) cats in
  if List.for_all (fun (_, m) -> m = None) mins then None
  else
    let parts =
      List.map
        (fun (n, m) -> match m with Some (v, _) -> Printf.sprintf "%s %d" n v | None -> n ^ " -")
        mins
    in
    let worst =
      List.fold_left
        (fun acc (_, m) ->
          match (m, acc) with
          | Some (v, p), Some (w, _) when v < w -> Some (v, p)
          | Some x, None -> Some x
          | _ -> acc)
        None mins
    in
    Some
      ("lighthouse  " ^ String.concat " \xc2\xb7 " parts
      ^
      match worst with
      | Some (_, page) when List.length pages > 1 -> "   lowest: " ^ page
      | _ -> "")

(* The exemptions line: how many elements data-reason exempts, on which pages; none, no line. *)
let reasons_line (seen : Lfm_check.Site.page list) =
  match List.filter (fun (p : Lfm_check.Site.page) -> p.reasons > 0) seen with
  | [] -> None
  | some ->
      let total = List.fold_left (fun n (p : Lfm_check.Site.page) -> n + p.reasons) 0 some in
      let sorted =
        List.stable_sort (fun (a : Lfm_check.Site.page) b -> compare b.reasons a.reasons) some
      in
      Some
        (Printf.sprintf "data-reason  %d exemption%s: %s" total
           (if total = 1 then "" else "s")
           (String.concat ", "
              (List.map
                 (fun (p : Lfm_check.Site.page) -> Printf.sprintf "%s %d" p.name p.reasons)
                 (List.filteri (fun i _ -> i < 5) sorted)
              @ if List.length sorted > 5 then [ "…" ] else [])))

let reasons_json (seen : Lfm_check.Site.page list) : Lfm_base.Json.t =
  `Assoc
    (List.filter_map
       (fun (p : Lfm_check.Site.page) ->
         if p.reasons > 0 then Some (p.name, `Int p.reasons) else None)
       seen)

let lighthouse_json (seen : Lfm_check.Site.page list) =
  let pages = List.map (fun (p : Lfm_check.Site.page) -> (p.name, p.scores)) seen in
  let module L = Lfm_check.Lighthouse in
  let opt = function Some v -> `Int v | None -> `Null in
  let ms v = `Int (Float.to_int (Float.round v)) in
  `List
    (List.map
       (fun (page, (s : L.scores)) ->
         `Assoc
           ([
              ("page", `String page);
              ("performance", opt s.performance);
              ("accessibility", opt s.accessibility);
              ("bestPractices", opt s.best_practices);
              ("seo", opt s.seo);
            ]
           @
           match s.metrics with
           | Some m ->
               [
                 ( "metrics",
                   `Assoc
                     [
                       (* Whole milliseconds, and layout shift to three places, as Lighthouse shows them. *)
                       ("fcp", ms m.fcp);
                       ("lcp", ms m.lcp);
                       ("si", ms m.si);
                       ("tbt", ms m.tbt);
                       ("cls", `Float (Float.round (m.cls *. 1000.) /. 1000.));
                     ] );
               ]
           | None -> []))
       pages)

let%fixture research =
  {
    Lfm_research.Research_check.shortfalls = [];
    voices = 0;
    peers = 0;
    batches = 0;
    platforms = [];
    dated = 0;
    oldest = None;
    newest = None;
    recent = 0;
    latest = None;
  }

let%fixture page ?(stores_only = true) () =
  brief
    {
      Brief.path = "/";
      dir = ".";
      research;
      research_findings = 0;
      concept = None;
      starter = true;
      in_site = false;
      stores_only;
      phase = Brief.Research;
    }

let%fixture made ?(stores = true) ?(owner = []) ?step kind =
  {
    Build.kind;
    name = Lfm_deliver.Kind.name kind;
    page = "/";
    editions = [];
    folder = Some ("distribution/" ^ Lfm_deliver.Kind.name kind);
    public = None;
    step;
    stores;
    owner;
  }

let%test "pending: a book being written, never the optional page once the book is built" =
  let with_book step = { no_work with briefs = [ page () ]; deliverables = [ made ?step Book ] } in
  (match pending (with_book (Some "write chapter 3")) with
    | Some (`Deliverable "book") -> true
    | _ -> false)
  && pending (with_book None) = None
  && match pending { no_work with briefs = [ page () ] } with Some (`Page _) -> true | _ -> false

(* The Codex trial (2026-12-13): a spreadsheet sold only in shops, the page deferred by the owner,
   and lfm's next step and Stop hook still asked for the sales page. *)
let%test
    "products built for shops make the page optional: the next step is the owner's, nothing is \
     pending" =
  let open_question =
    Rule.report Lfm_concept.Concept_rule.open_ "Open question in Deliverables: titles" ~fix:"x"
  in
  let sheet =
    {
      no_work with
      briefs = [ page () ];
      deliverables =
        [
          made
            ~owner:[ "the Google Sheets masters, 4 of 4 still to link (spreadsheet.sheets)" ]
            Spreadsheet;
        ];
      findings = [ open_question ];
    }
  in
  let n = next sheet in
  pending sheet = None
  && n.phase = "owner"
  && Text.contains n.text "the spreadsheet is built for the shops"
  && Text.contains (next { sheet with deliverables = [ made Paper ] }).text
       "the paper is built: its PDF, HTML version and references"
  && Text.contains n.text "Google Sheets masters, 4 of 4"
  && Text.contains n.text "1 open question in concept.md"
  && (not (Text.contains n.text "lfm-implementation"))
  (* Sold on the page, or not built yet: the page is work as before. *)
  && (match pending { sheet with deliverables = [ made ~stores:false Spreadsheet ] } with
    | Some (`Page _) -> true
    | _ -> false)
  && (match pending { sheet with briefs = [ page ~stores_only:false () ] } with
    | Some (`Page _) -> true
    | _ -> false)
  &&
  match pending { sheet with deliverables = [ made ~step:"write listing.md" Spreadsheet ] } with
  | Some (`Deliverable "spreadsheet") -> true
  | _ -> false

let%test "the exemptions line counts data-reason per page, most first; none, no line" =
  let p name reasons = { Lfm_check.Site.name; scores = Lfm_check.Lighthouse.none; reasons } in
  reasons_line [ p "/a/" 1; p "/b/" 0; p "/c/" 3 ] = Some "data-reason  4 exemptions: /c/ 3, /a/ 1"
  && reasons_line [ p "/a/" 0 ] = None

let%test
    "only a successful full publication retires old listing files [budget 600ms: four site builds]"
    =
  site_with [ "a"; "b" ] @@ fun root ->
  let file = Filename.concat root (".lfm/listing/" ^ Lfm_deliver.Painted.key [ "old" ] ^ ".jpg") in
  Fs.write_atomic file "keep";
  let stays () = Fs.read file = Some "keep" in
  let page = Filename.concat root "a/page.html" in
  let html = Fs.read_exn page in
  let partial = targets [ Filename.concat root "a" ] in
  let project = Result.get_ok (Discover.discover Project.fs root) in
  partial.published <> [] && stays ()
  && (held ~publish:false ~par:Lfm_par.sequential project).published = []
  && stays ()
  && (Fs.write_atomic page "{{";
      (targets [ root ]).published = [] && stays ())
  &&
  (Fs.write_atomic page html;
   (targets [ root ]).published <> [] && not (Sys.file_exists file))

let%test
    "a shop keeps every listing through full rebuilds, a live swap hit and another page's compile \
     [budget 6000ms: a real two-language shop, warm builds and removal]" =
  site_with [ "budget"; "other" ] @@ fun root ->
  Lfm_deliver.Painted.forget ();
  let write rel = Fs.write_atomic (Filename.concat root rel) in
  write "lfm-root.json"
    {|{"url":"https://c.dev","language":"en","description":"A test page.","seller":{"name":"Fox & Co"}}|};
  List.iter
    (fun f ->
      match Fs.read (Filename.concat "../spreadsheet/testdata/budget" f) with
      | Some s -> write ("budget/deliverables/spreadsheet/" ^ f) s
      | None -> failwith f)
    [ "workbook.json"; "concept.md"; "listing.md"; "listing.de.md" ];
  let sheets =
    {|"sheets":{"en":"https://docs.google.com/spreadsheets/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/edit","en-example":"https://docs.google.com/spreadsheets/d/2AbCdEfGhIjKlMnOpQrStUvWxYz/edit","de":"https://docs.google.com/spreadsheets/d/3AbCdEfGhIjKlMnOpQrStUvWxYz/edit","de-example":"https://docs.google.com/spreadsheets/d/4AbCdEfGhIjKlMnOpQrStUvWxYz/edit"}|}
  in

  write "budget/lfm.json"
    ({|{"title":"Budget","deliverables":{"spreadsheet":{"sell":"shops",|} ^ sheets ^ "}}}");
  let dir = Filename.concat root ".lfm/listing" in
  let files () =
    Fs.entries dir |> List.sort compare
    |> List.map (fun name -> (name, Digest.file (Filename.concat dir name)))
  in
  let full () =
    let project = Result.get_ok (Discover.discover Project.fs root) in
    Stage.run ~scope:root ~ambient:(Build.ambient (Lfm_base.Day.today ())) @@ fun () ->
    let s = held ~preview:ignore ~par:Lfm_par.sequential project in
    s.published <> []
  in
  let first = full () in
  let live = files () in
  let dir_id () = Fs.identity (Filename.concat root "_output") in
  let first_dir = dir_id () in
  write (".lfm/listing/" ^ Lfm_deliver.Painted.key [ "obsolete" ] ^ ".jpg") "old";
  let again () = full () && files () = live in
  let unchanged = first && List.length live = 14 && again () && dir_id () = first_dir && again () in
  let partial = targets [ Filename.concat root "other" ] in
  let preserved = partial.published <> [] && files () = live in
  Unix.rename (Filename.concat root "budget/deliverables") (Filename.concat root ".removed");
  write "budget/lfm.json" {|{"title":"Budget"}|};
  (* Primary publication succeeds, but the old shop cannot be replaced. *)
  let shelf = Filename.concat root "_distribution" in
  let blocked = Filename.concat root ".lfm/blocked" in
  Fs.mkdir_p blocked;
  Unix.rename shelf (Filename.concat blocked "shop");
  Unix.symlink (Filename.concat blocked "shop") shelf;
  let failed =
    Unix.chmod blocked 0o555;
    Fun.protect ~finally:(fun () -> Unix.chmod blocked 0o755) (fun () -> targets [ root ])
  in
  let retained =
    failed.published <> []
    && files () = live
    && List.exists
         (fun (d : Diagnostic.t) -> d.rule = Rule.id Compile_rules.leftover)
         failed.findings
  in
  Unix.unlink shelf;
  Unix.rename (Filename.concat blocked "shop") shelf;
  let removed = full () && files () = [] in
  Lfm_deliver.Painted.forget ();
  unchanged && preserved && retained && removed

let%test
    "links.unknown follows the config's level: an error, a warning, or off, and only that rule \
     [budget 900ms: three compiles]" =
  site_with [ "index"; "b" ] @@ fun root ->
  let w rel s = Fs.write_atomic (Filename.concat root rel) s in
  let page = Fs.read_exn (Filename.concat root "b/page.html") in
  w "index/page.html"
    (Text.replace_all page ~sub:"<p>x</p>"
       ~by:{|<p><a href="/b">B</a> <a href="/privacy">Privacy</a> <a href="">empty</a></p>|});
  let said level =
    w "lfm-root.json"
      (Printf.sprintf
         {|{"url":"https://c.dev","language":"en","description":"A test site.","rules":{%s}}|} level);
    List.filter_map
      (fun (d : Diagnostic.t) ->
        let id = Rule_id.to_string d.rule in
        if List.mem id [ "links.unknown"; "links.syntax" ] then Some (id, d.severity) else None)
      (targets [ root ]).findings
    |> List.sort compare
  in
  let syntax = ("links.syntax", Severity.Error) in
  said "" = [ syntax; ("links.unknown", Severity.Error) ]
  && said {|"links.unknown":"warn"|} = [ syntax; ("links.unknown", Severity.Warning) ]
  && said {|"links.unknown":"off"|} = [ syntax ]
