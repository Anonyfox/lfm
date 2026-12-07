(* lfm compile, end to end (section 7): each target discovered, targets in one site merged into one
   run, the site locked, compiled, published when it has no errors, and its image cache swept after a
   full build. *)
open Lfm_base
open Lfm_site

type summary = {
  pages : int;
  findings : Diagnostic.t list;
  published : string list;
  encoded : int;
  encode_seconds : float;
}

let no_work = { pages = 0; findings = []; published = []; encoded = 0; encode_seconds = 0. }

let add a b =
  {
    pages = a.pages + b.pages;
    findings = a.findings @ b.findings;
    published = a.published @ b.published;
    encoded = a.encoded + b.encoded;
    encode_seconds = a.encode_seconds +. b.encode_seconds;
  }

(* Two targets in one site would compile it twice: each site, or standalone page, runs once, with the
   union of the targets' scopes. Order follows the first mention. *)
let projects targets =
  (* A target in a site already listed widens that entry's scope; the same standalone page again
     adds nothing; any other is a new entry. Built newest first, returned in mention order. *)
  let add acc target =
    match Prof.stage "discover" (fun () -> Discover.discover Project.fs target) with
    | Ok (Site more)
      when List.exists (function Ok (Discover.Site s) -> s.root = more.root | _ -> false) acc ->
        List.map
          (function
            | Ok (Discover.Site ({ root; scope; _ } as s)) when root = more.root ->
                Ok (Discover.Site { s with scope = List.sort_uniq compare (scope @ more.scope) })
            | other -> other)
          acc
    | Ok (Standalone p)
      when List.exists (function Ok (Discover.Standalone q) -> q.dir = p.dir | _ -> false) acc ->
        acc
    | r -> r :: acc
  in
  List.rev (List.fold_left add [] targets)

let root_of = function Discover.Site { root; _ } -> root | Discover.Standalone p -> p.dir

(* The compile itself, for a caller that holds the site's lock. *)
let held ~par project =
  let root = root_of project in
  let r = Build.compile ~par project in
  Prof.count "files probed or hashed" r.images.read;
  let summary =
    {
      pages = r.pages;
      findings = r.findings;
      published = [];
      encoded = r.images.encoded;
      encode_seconds = r.images.seconds;
    }
  in
  if List.exists (fun (d : Diagnostic.t) -> d.severity = Severity.Error) r.findings then summary
  else
    let dir = Build.output_dir project in
    match
      Prof.stage "publish" (fun () ->
          Publish.publish ~par ~keep_rest:r.partial
            ~spare:(Filename.concat root ".lfm/output")
            ~dir r.outputs)
    with
    | Ok warnings ->
        (* After a full build, the cache keeps only what this site uses (6.3). *)
        if not r.partial then Media.sweep ~cache:r.images.cache ~used:r.images.used;
        {
          summary with
          published = [ dir ];
          findings =
            summary.findings
            @ List.map
                (fun w ->
                  Rule.report Compile_rules.leftover w
                    ~fix:"Remove it by hand; the next compile also tries again.")
                warnings;
        }
    | Error e ->
        {
          summary with
          findings =
            summary.findings
            @ [
                Rule.report Compile_rules.failed
                  ("Could not write the output: " ^ e)
                  ~fix:"Check that the folder is writable.";
              ];
        }

(* A lock that could not be taken, as the finding lfm compile reports. *)
let locked_out failure =
  let message, fix =
    match failure with
    | Lock.Busy m -> (m, "Wait for that compile to finish, or stop it, then run lfm again.")
    | Lock.Cannot_open m -> (m, "Check that the site's .lfm/ folder can be written.")
  in
  { no_work with findings = [ Rule.report Compile_rules.failed message ~fix ] }

let one ~par ~on_wait project =
  match Lock.with_lock ~root:(root_of project) ~on_wait (fun () -> held ~par project) with
  | Ok s -> s
  | Error failure -> locked_out failure

let targets ?(par = Lfm_par.sequential) ?(on_wait = ignore) ?(around = fun _ run -> run ()) targets
    =
  List.fold_left
    (fun acc p ->
      add acc
        (match p with
        | Ok project -> around project (fun () -> one ~par ~on_wait project)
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

let%test "a compile publishes a clean site [budget 400ms: a whole compile]" =
  site_with [ "a"; "b" ] @@ fun root ->
  let s = targets [ root ] in
  s.pages = 2
  && (not (List.exists (fun (d : Diagnostic.t) -> d.severity = Severity.Error) s.findings))
  && List.length s.published = 1
  && Sys.file_exists (Filename.concat (List.hd s.published) "a/index.html")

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
