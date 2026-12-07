(* The compile service (sections 8 and 9): every compile of a whole project records its verdict for
   the digest of the sources it read, and the hook (and lfm dev) reuse a verdict stored for the same
   digest instead of compiling again. *)
module C = Lfm_compile.Compile

(* Only a compile of every page is the verdict of the sources: one of part of a site is not. *)
let whole (p : Lfm_site.Discover.project) =
  match p with
  | Standalone _ -> true
  | Site { pages; scope; _ } -> List.length scope = List.length pages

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
    }
  in
  let root = State.root project in
  (try
     if
       whole project
       && Lfm_compile.Prof.stage "digest again" (fun () -> Sources.digest project) = digest
     then (
       Verdict.store root v;
       Verdict.append root v)
   with Sys_error _ | Unix.Unix_error _ -> ());
  v

(* A compile wrapped for lfm compile: it always runs, and its verdict is recorded. *)
let around project run =
  let digest =
    try Lfm_compile.Prof.stage "digest" (fun () -> Sources.digest project)
    with Sys_error _ | Unix.Unix_error _ -> ""
  in
  let t0 = Unix.gettimeofday () in
  let s = run () in
  if digest <> "" then ignore (record project ~digest ~ms:((Unix.gettimeofday () -. t0) *. 1000.) s);
  s

(* The verdict of the sources as they are: stored, or compiled now. *)
let verdict ?(par = Lfm_par.sequential) ?(on_wait = ignore) project =
  let digest = Sources.digest project in
  match Verdict.find (State.root project) digest with
  | Some v -> (v, `Stored)
  | None ->
      let t0 = Unix.gettimeofday () in
      let s = C.one ~par ~on_wait project in
      (record project ~digest ~ms:((Unix.gettimeofday () -. t0) *. 1000.) s, `Compiled)
