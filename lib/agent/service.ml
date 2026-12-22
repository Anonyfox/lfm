(* The hook and lfm compile share verdicts by source digest. Dev has the changes themselves. *)
open Lfm_base
module C = Lfm_compile.Compile

(* Only a compile of every page is the verdict of the sources: one of part of a site is not. *)
let whole (p : Lfm_site.Discover.project) =
  match p with
  | Standalone p -> p.products = []
  | Site { pages; scope; _ } ->
      List.length scope = List.length pages
      && List.for_all (fun (p : Lfm_site.Discover.page) -> p.products = []) pages

(* A compile that could not take the lock or write its output says nothing about the sources: the
   next one must run again, not reuse it. *)
let environmental (s : C.summary) =
  List.exists
    (fun (d : Lfm_base.Diagnostic.t) -> d.rule = Lfm_base.Rule.id Lfm_compile.Compile_rules.failed)
    s.findings

(* The verdict of a compile just made. Stored only when the sources did not change while it ran, so
   a stored verdict is always the verdict of its digest. *)
let summary ~digest ~ms (s : C.summary) =
  {
    Verdict.digest;
    pages = s.pages;
    ms;
    findings = s.findings;
    published = s.published <> [];
    time = Unix.gettimeofday ();
    next = (C.next s).text;
    progress = C.progress s;
    unfinished =
      (match C.pending s with
      | Some (`Page b) -> Lfm_compile.Brief.phase_name b.phase
      | Some (`Deliverable kind) -> kind
      | None -> "");
    scores =
      List.map
        (fun (p : Lfm_compile.Build.scored) ->
          {
            Verdict.path = p.path;
            intensity = p.intensity;
            performance = p.scores.performance;
            accessibility = p.scores.accessibility;
            best_practices = p.scores.best_practices;
            seo = p.scores.seo;
          })
        s.scored;
  }

let record ?par project ~digest ~ms s =
  let v = summary ~digest ~ms s in
  let root = State.root project in
  (try
     if
       whole project
       && (not (environmental s))
       && Lfm_base.Prof.stage "digest again" (fun () -> Sources.digest ?par project) = digest
     then (
       Verdict.store root v;
       Verdict.append root v)
   with Sys_error _ | Unix.Unix_error _ -> ());
  v

(* A compile wrapped for lfm compile: a partial run can never supply a site verdict. *)
let around ~par project run =
  if not (whole project) then run ()
  else
    let digest =
      try Lfm_base.Prof.stage "digest" (fun () -> Sources.digest ~par project)
      with Sys_error _ | Unix.Unix_error _ -> ""
    in
    let t0 = Unix.gettimeofday () in
    let s = run () in
    if digest <> "" then
      ignore (record ~par project ~digest ~ms:((Unix.gettimeofday () -. t0) *. 1000.) s);
    s

(* A different terminal build lent us its slot, or the site cannot hold
   a lock. Check without publishing or storing an unpublished verdict. *)
let unpublished ~par ~digest project =
  let start = Unix.gettimeofday () in
  let s = C.held ~par ~publish:false project in
  (summary ~digest ~ms:((Unix.gettimeofday () -. start) *. 1000.) s, `Compiled)

(* The verdict of the sources as they are: stored, or compiled now under the site's lock. Waiting
   for another compile usually means it compiled these very sources: after a wait the digest is
   taken again and a verdict it stored is reused, so parallel hooks of one edit compile once. *)
let verdict ?(par = Lfm_par.sequential) ?(on_wait = ignore) ?(wait = 60.) project =
  let root = State.root project in
  let digest = Sources.snapshot ~par project in
  match Verdict.find root digest with
  | Some v -> Ok (v, `Stored)
  | None -> (
      let waited = ref false in
      let on_wait () =
        waited := true;
        on_wait ()
      in
      let locked () =
        let digest = if !waited then Sources.snapshot ~par project else digest in
        match if !waited then Verdict.find root digest else None with
        | Some v -> (v, `Stored)
        | None ->
            let t0 = Unix.gettimeofday () in
            let s = C.held ~par project in
            (record ~par project ~digest ~ms:((Unix.gettimeofday () -. t0) *. 1000.) s, `Compiled)
      in
      match Lfm_compile.Lock.with_lock ~root:(C.root_of project) ~on_wait ~timeout:wait locked with
      | Ok r -> Ok r
      | Error (Busy m) -> Error m
      | Error (Cannot_open _) -> Ok (unpublished ~par ~digest project))

(* Discovery runs under the same ambient key as every stage of the build. *)
let discover ?snapshot ?trace root f =
  Stage.run ?trace ~scope:root ~ambient:(Lfm_compile.Build.ambient (Lfm_base.Day.today ()))
  @@ fun () ->
  Option.iter Stage.snapshot snapshot;
  f (Prof.stage "discover" (fun () -> Lfm_compile.Project.discover root))

let judge ?(par = Lfm_par.sequential) ?on_wait ?wait ?(borrowed = false) root =
  discover root @@ function
  | Error findings ->
      let digest =
        "structure-"
        ^ Digest.to_hex (Digest.string (String.concat "\n" (List.map Diagnostic.key findings)))
      in
      Ok (None, summary ~digest ~ms:0. { C.no_work with findings }, `Compiled)
  | Ok project ->
      let result =
        if borrowed then Ok (unpublished ~par ~digest:(Sources.snapshot ~par project) project)
        else verdict ~par ?on_wait ?wait project
      in
      Result.map (fun (v, how) -> (Some project, v, how)) result

let live ?trace ?schedule ~par ~snapshot ~preview root =
  let start = Unix.gettimeofday () in
  discover ?trace ~snapshot root @@ fun found ->
  let project, s =
    match found with
    | Error findings -> (None, { C.no_work with findings })
    | Ok p -> (Some p, C.held ?schedule ~par ~preview p)
  in
  let digest = Printf.sprintf "%s-%h" Stage.build_id start in
  let v = summary ~digest ~ms:((Unix.gettimeofday () -. start) *. 1000.) s in
  Verdict.append root v;
  (project, v, s)

(* A shared config can report errors for several products at the same location.
   Project the live inputs through the scoped stages, never by message or filename.
   A scoped answer does not replace the site's installed or recorded verdict. *)
let scoped ?manifest ~par ~root targets =
  let start = Unix.gettimeofday () in
  let s = C.scoped ?manifest ~par ~root targets in
  let digest = Printf.sprintf "%s-scoped-%h" Stage.build_id start in
  Rpc.Report (summary ~digest ~ms:((Unix.gettimeofday () -. start) *. 1000.) s, Details.encode s)

let remote ?(targets = []) ?manifest root =
  let rec rooted path =
    if path = root || Filename.dirname path = path then path
    else if Fs.identity path = Fs.identity root then root
    else Filename.concat (rooted (Filename.dirname path)) (Filename.basename path)
  in
  let files =
    List.map
      (fun path ->
        let p = Fs.absolute path in
        if String.starts_with ~prefix:(root ^ "/") p then p else rooted p)
      targets
  in
  let files = if List.for_all (( = ) root) files then [] else files in
  let deadline = Unix.gettimeofday () +. 3. in
  let rec ask () =
    match
      Rpc.call ~timeout:60. root
        (Rpc.request ~files ?session:(Tool.environment ()) ?manifest (Check Compile))
    with
    | Some (Answer (_, Report (v, details))) -> Details.decode v details
    | None
      when Unix.gettimeofday () < deadline && Sys.file_exists (Filename.concat root ".lfm/lock")
      -> (
        (* A starter can own the lock before the socket is ready. Don't wait for
           that lock as if it were held by a short-lived cold compile. *)
        match Lfm_compile.Lock.try_start ~root ignore with
        | Error (Busy _) ->
            Unix.sleepf 0.01;
            ask ()
        | _ -> None)
    | _ -> None
  in
  ask ()

(* ── Tests ── *)

(* A one-page site with its own state folder. *)
let%fixture site f =
  Testsite.with_state @@ fun d ->
  match Lfm_site.Discover.discover Lfm_compile.Project.fs (Testsite.site d) with
  | Ok project -> f project
  | Error _ -> false

let%test "a lock held past the wait: an error, and no verdict stored for the sources" =
  site @@ fun project ->
  let root = State.root project in
  match
    Lfm_compile.Lock.with_lock ~root:(C.root_of project) (fun () -> verdict ~wait:0.01 project)
  with
  | Ok (Error why) -> Lfm_base.Text.contains why "held" && Verdict.latest root = None
  | _ -> false

let%test "a compile that could not take the lock is not the verdict of the sources" =
  site @@ fun project ->
  let s =
    around ~par:Lfm_par.sequential project (fun () ->
        C.locked_out (Lfm_compile.Lock.Busy "Another compile."))
  in
  s.findings <> [] && Verdict.latest (State.root project) = None

let%test
    "a hook that waited for another compile of the same sources reuses its verdict [budget 1500ms: \
     one compile while another domain waits]" =
  site @@ fun project ->
  let waiting = Atomic.make false in
  let held =
    Lfm_compile.Lock.with_lock ~root:(C.root_of project) (fun () ->
        let other =
          Domain.spawn (fun () -> verdict ~on_wait:(fun () -> Atomic.set waiting true) project)
        in
        while not (Atomic.get waiting) do
          Domain.cpu_relax ()
        done;
        (* This compile stores the verdict while the other hook waits for the lock. *)
        ( around ~par:Lfm_par.sequential project (fun () -> C.held ~par:Lfm_par.sequential project),
          other ))
  in
  match held with
  | Ok (s, other) -> (
      match Domain.join other with
      | Ok (v, `Stored) ->
          s.findings = v.findings
          && Verdict.errors v = 0
          && List.map (fun (p : Verdict.score) -> (p.path, p.intensity)) v.scores
             = [ ("/", Lfm_base.Intensity.Restrained) ]
          && List.for_all (fun (p : Verdict.score) -> p.seo <> None) v.scores
      | _ -> false)
  | Error _ -> false

let%test
    "live publishes from memory without a source scan or a stored verdict [budget 500ms: three \
     compiles]" =
  site @@ fun project ->
  let root = State.root project in
  let published = ref [] in
  let run paths =
    let snapshot = Snapshot.events ~root ~skip:[] paths in
    live ~par:Lfm_par.sequential ~snapshot ~preview:(fun files -> published := files.frames) root
  in
  let first = run [] in
  let outputs = !published in
  let disk () = Fs.identity (Lfm_compile.Build.output_dir project) in
  let before = disk () in
  published := [];
  let quiet = run [] in
  let stayed = !published = outputs && disk () = before in
  Testsite.write root "index/page.html" "{{";
  let second = run [ Filename.concat root "index/page.html" ] in
  match (first, quiet, second) with
  | (_, v, _), (_, same, _), (_, bad, _) ->
      stayed
      && disk () = before
      && v.findings = same.findings && v.published && (not bad.published) && outputs <> []
      && (not
            (List.exists (fun (o : Lfm_compile.Build.frame) -> o.output = "index.html") !published))
      && (not (Sys.file_exists (State.file root "sources")))
      && Verdict.latest root = None
      && Sys.file_exists (Verdict.events root)

let%test "when the site cannot hold a lock the hook still checks it without publishing" =
  site @@ fun project ->
  let root = C.root_of project in
  Fs.write_atomic (Filename.concat root ".lfm") "occupied";
  match verdict project with
  | Ok (v, `Compiled) -> v.pages = 1 && (not v.published) && Verdict.find root v.digest = None
  | _ -> false

let%test "the verdict key covers hidden public files at both levels and ignores private edits" =
  site @@ fun project ->
  let root = State.root project in
  let key () = Sources.digest project in
  let edit rel =
    Testsite.write root rel "first";
    let before = key () in
    Testsite.write root rel "second";
    key () <> before
  in
  List.for_all edit
    [
      "index/public/.well-known/probe.txt";
      "_public/.well-known/token";
      "index/public/.hidden";
      "_public/node_modules/example";
    ]
  && List.for_all
       (fun rel -> not (edit rel))
       [
         "index/public/.DS_Store";
         "_public/Thumbs.db";
         "_public/desktop.ini";
         "index/public/file~";
         "index/.hidden";
         ".lfm/cache";
         "other/public/.hidden";
       ]
  &&
  let before = key () in
  Testsite.write (Lfm_compile.Build.output_dir project) "out" "generated";
  key () = before

let%test "a public symlink cannot pull outside contents into a verdict key" =
  site @@ fun project ->
  let root = State.root project in
  let outside = Filename.concat (Filename.dirname root) "outside" in
  Testsite.write outside "token" "first";
  Testsite.write root "_public/readme" "file";
  Unix.symlink outside (Filename.concat root "_public/.well-known");
  Unix.symlink (Filename.concat outside "token") (Filename.concat root "_public/.token");
  let before = Sources.digest project in
  Testsite.write outside "token" "second";
  Sources.digest project = before

let%test
    "only a complete merged scope scans and records a site verdict [budget 500ms: two compiles]" =
  Testsite.with_state @@ fun d ->
  let root = Testsite.site d in
  Testsite.write root "about/lfm.json" {|{"title":"About"}|};
  Testsite.write root "about/page.html" (Testsite.page ());
  let index = Filename.concat root "index" and about = Filename.concat root "about" in
  (* A scan drops a stale stamp even when all fixture files are too new to cache. *)
  let stamps = State.file root "sources" and stale = "gone\tstamp\thash\n" in
  Fs.write_atomic stamps stale;
  let scanned () = Fs.read stamps <> Some stale in
  let partial = C.targets ~around:(around ~par:Lfm_par.sequential) [ index; index ] in
  partial.pages = 1
  && (not (scanned ()))
  && Verdict.latest root = None
  &&
  let all = C.targets ~around:(around ~par:Lfm_par.sequential) [ about; index; about ] in
  all.pages = 2 && scanned () && Option.is_some (Verdict.latest root)

let%test
    "editing a source during a whole compile prevents verdict reuse [budget 300ms: one compile]" =
  site @@ fun project ->
  let root = State.root project in
  let result =
    around ~par:Lfm_par.sequential project (fun () ->
        let s = C.held ~par:Lfm_par.sequential project in
        Testsite.write root "index/page.html" "changed";
        s)
  in
  result.pages = 1 && result.published <> [] && Verdict.latest root = None
