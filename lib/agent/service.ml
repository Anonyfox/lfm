(* The compile service (sections 8 and 9): every compile of a whole project records its verdict for
   the digest of the sources it read, and the hook (and lfm dev) reuse a verdict stored for the same
   digest instead of compiling again. *)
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
let record project ~digest ~ms (s : C.summary) =
  let v =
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
  in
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
let resolve ?scanned ?(par = Lfm_par.sequential) ?(on_wait = ignore) ?(wait = 60.) ?(fresh = false)
    project =
  let root = State.root project in
  let digest = match scanned with Some d -> d | None -> Sources.snapshot project in
  match if fresh then None else Verdict.find root digest with
  | Some v -> Ok (v, `Stored)
  | None -> (
      let waited = ref false in
      let on_wait () =
        waited := true;
        on_wait ()
      in
      let locked () =
        let digest = if !waited then Sources.snapshot project else digest in
        match if !waited && not fresh then Verdict.find root digest else None with
        | Some v -> (v, `Stored)
        | None ->
            let t0 = Unix.gettimeofday () in
            let s = C.held ~par project in
            (record project ~digest ~ms:((Unix.gettimeofday () -. t0) *. 1000.) s, `Compiled)
      in
      match Lfm_compile.Lock.with_lock ~root:(C.root_of project) ~on_wait ~timeout:wait locked with
      | Ok r -> Ok r
      | Error (Busy m | Cannot_open m) -> Error m)

let verdict ?par ?on_wait ?wait ?fresh project = resolve ?par ?on_wait ?wait ?fresh project

(* The verdict of whatever is at [root] now, discovered afresh: a page added or removed since the
   last call is in it. A folder lfm cannot read as a site is a verdict of its structure findings,
   reported like any other and never stored. *)
let judge ?par ?on_wait ?wait ?fresh ?previous root =
  Lfm_base.Stage.run ~scope:root ~ambient:(Lfm_compile.Build.ambient (Lfm_research.Day.today ()))
  @@ fun () ->
  (* The walk needed for the digest also validates discovery on a running site. If the
     project changed type or root, its output exclusions differ: take the digest again. *)
  let before =
    Option.map (fun p -> (Lfm_compile.Build.output_dir p, Sources.snapshot p)) previous
  in
  match Lfm_base.Prof.stage "discover" (fun () -> Lfm_compile.Project.discover root) with
  | Ok project ->
      Result.map
        (fun (v, how) -> (Some project, v, how))
        (let scanned =
           Option.bind before (fun (out, d) ->
               if out = Lfm_compile.Build.output_dir project then Some d else None)
         in
         resolve ?scanned ?par ?on_wait ?wait ?fresh project)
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
