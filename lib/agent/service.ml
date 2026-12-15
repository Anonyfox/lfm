(* The hook and lfm compile share verdicts by source digest. Dev has the changes themselves. *)
open Lfm_base
module C = Lfm_compile.Compile

(* Only a compile of every page is the verdict of the sources: one of part of a site is not. *)
let whole (p : Lfm_site.Discover.project) =
  match p with
  | Standalone _ -> true
  | Site { pages; scope; _ } -> List.length scope = List.length pages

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

let record project ~digest ~ms s =
  let v = summary ~digest ~ms s in
  let root = State.root project in
  (try
     if
       whole project
       && (not (environmental s))
       && Lfm_base.Prof.stage "digest again" (fun () -> Sources.digest project) = digest
     then (
       Verdict.store root v;
       Verdict.append root v)
   with Sys_error _ | Unix.Unix_error _ -> ());
  v

(* A compile wrapped for lfm compile: it always runs, and its verdict is recorded. *)
let around project run =
  let digest =
    try Lfm_base.Prof.stage "digest" (fun () -> Sources.digest project)
    with Sys_error _ | Unix.Unix_error _ -> ""
  in
  let t0 = Unix.gettimeofday () in
  let s = run () in
  if digest <> "" then ignore (record project ~digest ~ms:((Unix.gettimeofday () -. t0) *. 1000.) s);
  s

(* The verdict of the sources as they are: stored, or compiled now under the site's lock. Waiting
   for another compile usually means it compiled these very sources: after a wait the digest is
   taken again and a verdict it stored is reused, so parallel hooks of one edit compile once. *)
let verdict ?(par = Lfm_par.sequential) ?(on_wait = ignore) ?(wait = 60.) project =
  let root = State.root project in
  let digest = Sources.snapshot project in
  match Verdict.find root digest with
  | Some v -> Ok (v, `Stored)
  | None -> (
      let waited = ref false in
      let on_wait () =
        waited := true;
        on_wait ()
      in
      let locked () =
        let digest = if !waited then Sources.snapshot project else digest in
        match if !waited then Verdict.find root digest else None with
        | Some v -> (v, `Stored)
        | None ->
            let t0 = Unix.gettimeofday () in
            let s = C.held ~par project in
            (record project ~digest ~ms:((Unix.gettimeofday () -. t0) *. 1000.) s, `Compiled)
      in
      match Lfm_compile.Lock.with_lock ~root:(C.root_of project) ~on_wait ~timeout:wait locked with
      | Ok r -> Ok r
      | Error (Busy m | Cannot_open m) -> Error m)

(* Structural findings have no project and never go to disk. *)
let discover ?snapshot root compile =
  Stage.run ~scope:root ~ambient:(Lfm_compile.Build.ambient (Lfm_research.Day.today ()))
  @@ fun () ->
  Option.iter Stage.snapshot snapshot;
  match Prof.stage "discover" (fun () -> Lfm_compile.Project.discover root) with
  | Ok project -> Result.map (fun (v, how) -> (Some project, v, how)) (compile project)
  | Error ds ->
      Ok
        ( None,
          {
            Verdict.digest =
              "structure-"
              ^ Digest.to_hex
                  (Digest.string (String.concat "\n" (List.map Lfm_base.Diagnostic.key ds)));
            pages = 0;
            ms = 0.;
            findings = ds;
            published = false;
            time = Unix.gettimeofday ();
            next = "fix the first error above and compile again";
            progress = "";
            unfinished = "";
            scores = [];
          },
          `Compiled )

let judge ?par ?on_wait ?wait root = discover root (verdict ?par ?on_wait ?wait)

let live ~par ~snapshot ~on_publish root =
  let start = Unix.gettimeofday () in
  Result.map (fun (project, v, _) -> (project, v))
  @@ discover ~snapshot root
  @@ fun project ->
  match
    Lfm_compile.Lock.with_lock ~root:(C.root_of project) (fun () -> C.held ~par ~on_publish project)
  with
  | Error (Busy m | Cannot_open m) -> Error m
  | Ok s -> Ok (summary ~digest:"" ~ms:((Unix.gettimeofday () -. start) *. 1000.) s, `Compiled)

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
  let s = around project (fun () -> C.locked_out (Lfm_compile.Lock.Busy "Another compile.")) in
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
        (around project (fun () -> C.held ~par:Lfm_par.sequential project), other))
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
    live ~par:Lfm_par.sequential ~snapshot ~on_publish:(fun files -> published := files) root
  in
  let first = run [] in
  let outputs = !published in
  published := [];
  let quiet = run [] in
  let stayed = !published = [] in
  Testsite.write root "index/page.html" "{{";
  let second = run [ Filename.concat root "index/page.html" ] in
  match (first, quiet, second) with
  | Ok (_, v), Ok (_, same), Ok (_, bad) ->
      stayed && v.findings = same.findings && v.published && (not bad.published) && outputs <> []
      && !published = []
      && (not (Sys.file_exists (State.file root "sources")))
      && Verdict.latest root = None
  | _ -> false
