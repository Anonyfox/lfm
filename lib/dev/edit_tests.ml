(* The compiler's edit sequence exercises source kinds. Here both copies
   see the same saves, but only one has a schedule, memory and sessions. *)
let%fixture sequence seed par =
  let open Lfm_base in
  let open Lfm_agent in
  let open Lfm_compile in
  Lfm_testkit.with_temp_dir "lfm-live-edits" @@ fun d ->
  State.with_base (Filename.concat d "state") @@ fun () ->
  let root = Filename.concat d "warm" and cold = Filename.concat d "cold" in
  Fun.protect ~finally:(fun () -> List.iter Stage.forget [ root; cold ]) @@ fun () ->
  let write rel text =
    List.iter (fun dir -> Fs.write_atomic (Filename.concat dir rel) text) [ root; cold ]
  in
  let random = Random.State.make [| seed |] in
  let a, b = if Random.State.bool random then ("a", "b") else ("b", "a") in
  let name p = p ^ "/page.html" in
  let file p = Filename.concat root (name p) in
  let html p body =
    Printf.sprintf
      {|<!doctype html><html lang="en"><head><title>%s</title></head><body><main><h1>%s</h1>
%s
</main></body></html>|}
      p p body
  in
  write "lfm-root.json" {|{"url":"https://edit.test","language":"en","description":"Example."}|};
  List.iter
    (fun p ->
      write (p ^ "/lfm.json") (Printf.sprintf {|{"title":"Page %s"}|} p);
      write (name p) (html p "First"))
    [ a; b; "third" ];
  let sessions = Sessions.create ~root ~url:"preview" in
  let call id action files = Sessions.tool sessions (Rpc.request ~files (Check action)) id in
  let changes = ref [] and expected = Hashtbl.create 4 and prior = ref [] in
  let save p owner body =
    write (name p) (html p body);
    Hashtbl.replace expected (file p) owner;
    changes := Sessions.observe sessions (file p) :: !changes
  in
  let served = Preview.create () and drawn = Hashtbl.create 4 in
  let attempts = ref (Schedule.retries ()) in
  let live ?(during = ignore) () =
    let trace = Stage.trace ~early:(fun _ _ -> ()) in
    let snapshot = Snapshot.events ~root ~skip:[] (List.map Windows.file !changes) in
    let frames = ref None in
    let plan = ref None in
    let rank () =
      during (Option.get !plan);
      fun p -> if p = "/" ^ a then Schedule.Waiting else Other
    in
    let schedule = Schedule.create !attempts ~rank in
    plan := Some schedule;
    let project, _, s =
      try Service.live ~schedule ~par ~snapshot ~trace ~preview:(fun v -> frames := Some v) root
      with Schedule.Stale ->
        Schedule.retry schedule;
        raise Schedule.Stale
    in
    let graph = Impact.create ?previous:(Sessions.graph sessions) root project trace in
    Sessions.update sessions graph (List.rev !changes) s;
    changes := [];
    attempts := Schedule.retries ();
    (s, Option.get !frames)
  in
  let compare_run () =
    let s, warm = live () in
    Lfm_compile.Build.forget cold;
    let project = Result.get_ok (Lfm_site.Discover.discover Project.fs cold) in
    let frames = ref None in
    let reference = Compile.held ~publish:false ~preview:(fun v -> frames := Some v) ~par project in
    let bytes findings = List.map (fun d -> Json.to_string (Diagnostic.to_json d)) findings in
    let normalized = List.map (Text.replace_all ~sub:cold ~by:root) (bytes reference.findings) in
    if bytes s.findings <> normalized || s.scored <> reference.scored then failwith "verdict";
    (* Only local page bodies vary. All other findings start unowned and
       keep their original owners until the finding disappears. *)
    let owner (diag : Diagnostic.t) =
      let path =
        Option.fold ~none:"" ~some:(fun (l : Diagnostic.location) -> l.file) diag.location
      in
      let key = (diag.rule, path, diag.message) in
      let author =
        match List.assoc_opt key !prior with
        | Some author -> author
        | None -> Option.value ~default:"person" (Hashtbl.find_opt expected path)
      in
      if Sessions.by sessions diag <> author then failwith ("owner " ^ path ^ " " ^ diag.message);
      (key, author)
    in
    prior := List.map owner s.findings;
    Hashtbl.clear expected;
    let pages = List.map (fun (f : Build.frame) -> f.path) warm.frames in
    let first = Hashtbl.length drawn = 0 in
    let _, changed = Preview.update served ~first ~output:"" ~pages ~broken:[] warm in
    (* Model opening every view at startup, then redraw only on change. *)
    let changed =
      if first then (
        assert (changed = []);
        warm.frames)
      else changed
    in
    let files = Preview.resources served warm.files in
    List.iter
      (fun (f : Build.frame) ->
        Hashtbl.replace drawn f.path (Frames_view.paint ~files:(files f.path) ~paths:warm.paths f))
      changed;
    let oracle = Option.get !frames in
    if warm.frames <> oracle.frames then failwith "paint inputs";
    List.iter
      (fun (f : Build.frame) ->
        let images = Frames_view.paint ~files:oracle.files ~paths:oracle.paths f in
        if List.length images <> 3 || images <> Hashtbl.find drawn f.path then
          failwith ("frames " ^ f.path))
      oracle.frames
  in
  compare_run ();
  let bad p = Printf.sprintf {|<a href="https://%s.invalid/%d">Link</a>|} p seed in
  call "left" Pre [ file a ];
  call "right" Pre [ file b ];
  let save_a () = save a "left" (bad a) and save_b () = save b "right" (bad b) in
  if Random.State.bool random then (
    save_a ();
    save_b ())
  else (
    save_b ();
    save_a ());
  call "right" Hook [ file b ];
  call "left" Hook [ file a ];
  compare_run ();
  let hear who own other =
    let answer = Sessions.answer sessions who ~name:own ~ms:1. ~printed:false in
    if (not (Text.contains answer (name own))) || Text.contains answer (name other) then
      failwith "feedback";
    let gate = Sessions.gate sessions who own in
    if (not (Text.contains gate (name own))) || Text.contains gate (name other) then failwith "gate"
  in
  hear "left" a b;
  hear "right" b a;
  save "third" "person" (bad "third");
  compare_run ();
  call "left" Pre [];
  call "right" Pre [];
  save a "left, right" (bad "shared");
  call "left" Hook [];
  call "right" Hook [];
  compare_run ();
  call "right" Pre [ file a ];
  save a "right" "interrupted";
  save b "person" "fixed";
  (* The rank callback runs at the first verification boundary, after rendering.
     A second save there invalidates just one of the two misses. *)
  let graph = Option.get (Sessions.graph sessions) in
  for n = 1 to 2 do
    let resave = ref true in
    let during schedule =
      if !resave then (
        resave := false;
        save a "right" (bad ("replacement" ^ string_of_int n));
        Schedule.invalidate schedule (Impact.reaches graph (file a)))
    in
    match live ~during () with
    | exception Schedule.Stale -> ()
    | _ -> failwith "published an interrupted run"
  done;
  let next = Schedule.create !attempts ~rank:(fun () _ -> Other) in
  if Schedule.changing next <> [ "/" ^ a ] then failwith "lost a cancellation";
  call "right" Hook [ file a ];
  compare_run ();
  true

let%prop
    "overlapping sessions and a cancelled page match cold findings and pixels [budget 20000ms: 48 \
     site builds and three viewports per page]" =
  Fennec_hunt_prop.forall ~count:2 (Fennec_hunt_prop.Gen.int_range 0 1000000) (fun seed ->
      sequence seed Lfm_par.sequential && Lfm_par.run (sequence seed))

let%test
    "a rescan catches a missed edit and a branch change matches cold on both schedulers [budget \
     1500ms: sixteen live and cold page builds]" =
  let open Lfm_base in
  let open Lfm_compile in
  let open Lfm_agent in
  Lfm_testkit.with_temp_dir "lfm-rescan" @@ fun dir ->
  State.with_base (Filename.concat dir "state") @@ fun () ->
  let run par =
    let root = Filename.concat dir "root" in
    let file = Filename.concat root in
    let write rel = Fs.write_atomic (file rel) in
    Stage.forget root;
    write "lfm-root.json" {|{"url":"https://c.dev","language":"en","description":"Example."}|};
    write "index/lfm.json" {|{"title":"Index"}|};
    let template body = write "index/page.html" ("<main><h1>" ^ body ^ "</h1></main>") in
    let compare_run changes =
      let snapshot = Snapshot.events ~root ~skip:[] changes in
      let warm = ref None and cold = ref None in
      let _, _, actual = Service.live ~par ~snapshot ~preview:(fun p -> warm := Some p) root in
      let project = Result.get_ok (Lfm_site.Discover.discover Project.fs root) in
      Lfm_compile.Build.forget root;
      let expected = Compile.held ~par ~publish:false ~preview:(fun p -> cold := Some p) project in
      actual.findings = expected.findings
      && actual.scored = expected.scored
      && (Option.get !warm).frames = (Option.get !cold).frames
    in
    template "Before";
    let initial = compare_run [] in
    (* Populate event-aware entries. The cold compile above has no watcher snapshot. *)
    let prime () =
      Stage.forget root;
      ignore
        (Service.live ~par ~snapshot:(Snapshot.events ~root ~skip:[] [ root ]) ~preview:ignore root)
    in
    prime ();
    template "Missed";
    let rescan = compare_run [ root ] in
    prime ();
    template "After switch";
    write "index/page.css" "h1{color:teal}";
    let branch = List.init 1000 (fun i -> file ("removed/" ^ string_of_int i)) in
    let answer = compare_run (file "index" :: branch) in
    Stage.forget root;
    initial && rescan && answer
  in
  run Lfm_par.sequential && Lfm_par.run run
