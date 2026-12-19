open Lfm_base
module R = Lfm_agent.Rpc
module S = Lfm_agent.Sessions
module W = Lfm_agent.Windows
module Impact = Lfm_agent.Impact
module Schedule = Lfm_compile.Schedule

let day clock = int_of_float (Eio.Time.now clock /. 86400.)

let wake_at_midnight clock work =
  Eio.Time.sleep_until clock (float (day clock + 1) *. 86400.);
  Eio.Condition.broadcast work

let editor_file path = Fs.temporary (Filename.basename path)

(* A named save can arrive before the watch notification. Both paths apply
   the same editor exclusions, including when a tool supplies the temp name. *)
let named_change ~root ~state ~prior file =
  Fs.is_under ~dir:root file
  && (not (Fs.is_under ~dir:state file))
  && (not (editor_file file))
  && prior <> Some (Fs.stamp file)

let same_root root identity = Fs.identity root = identity

(* Only the event loop changes the queue. Workers see immutable snapshots
   of priorities and cancellations, and send findings back to the loop. *)
let start ~share ~par ~root ~sessions ~control ~sw ~clock ~skip ~compiling ~browsers ~install source
    =
  let identity = Fs.identity root in
  let mutex = Eio.Mutex.create () in
  let exclusive f = Eio.Mutex.use_rw ~protect:true mutex f in
  let state = Filename.concat root ".lfm" in
  let state_id = Fs.identity state in
  let watcher = Watch_sync.create ~state source in
  let skip = state :: skip in
  let rendered = ref None in
  let pending = ref [] and full = ref false and current = ref None in
  let events = Eio.Stream.create max_int and ready = Eio.Condition.create () in
  let work = Eio.Condition.create () in
  let serial = ref 0 and installed = ref (-1) and active = ref None in
  let waiting = ref [] and urgent = Atomic.make [] and candidates = ref [] in
  let requested = Atomic.make false in
  let priorities () =
    Atomic.set requested (!waiting <> []);
    match (!active, S.graph sessions) with
    | Some (_, _, writes), Some graph ->
        let wanted c =
          List.exists
            (fun (id, files) -> List.mem id (W.owners c) || List.mem (W.file c) files)
            !waiting
        in
        Atomic.set urgent
          (List.filter wanted writes
          |> List.concat_map (fun c -> Impact.reaches graph (W.file c))
          |> List.sort_uniq compare)
    | _ -> Atomic.set urgent []
  in
  let rank () =
    let first = Atomic.get urgent and open_ = Atomic.get browsers in
    fun p ->
      if List.mem p first then Schedule.Waiting else if List.mem p open_ then Browser else Other
  in
  Eio.Fiber.fork_daemon ~sw (fun () ->
      while true do
        let schedule, check, d, left, remaining, frames = Eio.Stream.take events in
        match !active with
        | Some (now, _, _) when now == schedule && Schedule.cancelled now = [] ->
            Option.iter
              (fun offer ->
                candidates := offer :: !candidates;
                Eio.Condition.broadcast ready)
              (check remaining frames d left)
        | _ -> ()
      done;
      `Stop_daemon);
  let day () = day clock in
  let last = ref (day ()) in
  let changed = Hashtbl.create 32 and retries = ref (Schedule.retries ()) in
  let anticipated = Hashtbl.create 8 in
  let fingerprint path =
    match Fs.stamp path with
    | None -> (None, None)
    | Some s ->
        ( Some s,
          if
            Fs.settled ~now:(Unix.gettimeofday ()) s
            || try (Unix.stat path).st_kind <> Unix.S_REG with Unix.Unix_error _ -> true
          then None
          else try Some (Digest.file path) with Sys_error _ -> None )
  in
  let observe path =
    let stamp = Fs.stamp path in
    Hashtbl.replace changed path stamp;
    incr serial;
    pending := S.observe sessions path :: !pending;
    match (!active, S.graph sessions) with
    | Some (schedule, _, _), Some graph when Impact.recorded graph path ->
        Schedule.invalidate schedule (Impact.reaches graph path)
    | _ -> ()
  in
  let change path =
    if not (editor_file path) then
      (* A named post-tool stat can beat this very event. *)
      match Hashtbl.find_opt anticipated path with
      | Some saved ->
          Hashtbl.remove anticipated path;
          if saved <> fingerprint path then observe path
      | None -> observe path
  in
  let rescan ~query =
    let paths = match S.graph sessions with None -> [] | Some graph -> Impact.changed graph in
    List.iter
      (fun path ->
        if
          Fs.is_under ~dir:root path
          && (not (List.exists (fun dir -> Fs.is_under ~dir path) skip))
          && not (List.exists (fun c -> W.file c = path) !pending)
        then change path)
      paths;
    (* If a build is already in flight it may still be reading an older
       snapshot. Only an installation at or beyond this version can answer. *)
    (* Pre and Wait still validate reads on an unreliable volume. A clean
       probe must not manufacture the next verdict that Wait is waiting for. *)
    if paths <> [] || (query <> R.Pre && query <> R.Wait) then (
      incr serial;
      full := true)
  in
  let drain () =
    if not (same_root root identity && same_root state state_id) then (
      Control.stop control 0;
      raise End_of_file);
    (* A lost stream is signalled by the root. Recover real edits without
       attributing the signal itself to a session. *)
    let lost = ref false in
    let change path = if path = root then lost := true else change path in
    match Watch_sync.drain watcher ~change with
    | Error why ->
        Control.stop control 1;
        failwith why
    | Ok () -> if !lost then rescan ~query:R.Hook
  in
  let named file =
    let prior = match Hashtbl.find_opt changed file with None -> S.stamp sessions file | s -> s in
    if named_change ~root ~state ~prior file then (
      Hashtbl.replace anticipated file (fingerprint file);
      observe file)
  in
  let refresh () =
    exclusive @@ fun () ->
    drain ();
    let first = !current = None in
    let writes = List.rev !pending in
    let recheck = !full in
    let changes = if recheck then [ root ] else List.map W.file writes in
    pending := [];
    full := false;
    last := day ();
    let waiting () = first || Atomic.get requested || Atomic.get browsers <> [] in
    let grant () = Share.renew share ~waiting:(waiting ()) in
    let schedule = Schedule.create ?previous:!rendered ~grant !retries ~rank in
    let version = !serial in
    active := Some (schedule, version, writes);
    priorities ();
    let previous = S.graph sessions in
    let check = S.early sessions writes in
    let early d left =
      if writes <> [] then
        let remaining = Schedule.remaining schedule in
        if match remaining with Some l -> l <> [] | None -> left > 0 then
          Eio.Stream.add events (schedule, check, d, left, remaining, Schedule.changed schedule)
    in
    let compile par =
      let trace = Stage.trace ~early in
      let snapshot = Snapshot.events ~root ~skip changes in
      let after = ref None in
      let preview outputs = after := Some outputs in
      let project, v, s = Lfm_agent.Service.live ~trace ~schedule ~par ~snapshot ~preview root in
      let graph =
        Prof.stage "dependencies" (fun () -> Impact.create ?previous root project trace)
      in
      (project, v, s, !after, graph)
    in
    compiling := true;
    let foreground = first || Control.foreground control in
    let result =
      Eio_unix.run_in_systhread (fun () ->
          Share.run share ~waiting:(waiting ()) @@ fun () ->
          try Some (if foreground then compile par else Lfm_par.background par compile)
          with Schedule.Stale -> None)
    in
    drain ();
    active := None;
    candidates := [];
    match (result, Schedule.cancelled schedule) with
    | Some (project, v, s, after, graph), [] ->
        Prof.stage "ownership" (fun () -> S.update sessions graph writes s);
        compiling := false;
        current := Some (v, s);
        installed := version;
        rendered := Some (Schedule.rendered schedule);
        S.changing sessions (Schedule.changing schedule);
        retries := Schedule.retries ();
        install ~first ~writes ~products:s.deliverables project v after;
        Eio.Condition.broadcast ready
    | _, cancelled ->
        Prof.count "cancelled pages" (List.length cancelled);
        Schedule.retry schedule;
        pending := !pending @ List.rev writes;
        full := recheck || !full
  in
  let check (r : R.request) =
    let id = Option.value ~default:"" r.session in
    (match r.action with
    | Check query ->
        Watch_sync.check watcher ~clock ~mode:(Control.mode control) ~drain
          ~rescan:(fun () -> rescan ~query)
          r
    | _ -> ());
    match r.action with
    | End ->
        S.leave sessions id;
        R.Feedback ""
    | Check Pre ->
        S.tool sessions r id;
        Eio.Condition.broadcast work;
        R.Feedback ""
    | Check Compile when r.files <> [] ->
        (* Compile targets are not edits. Use the same exclusive slot as a refresh,
           validating staged reads on disk even if a refresh is still pending. *)
        exclusive @@ fun () ->
        Eio_unix.run_in_systhread (fun () ->
            Share.run share ~waiting:true @@ fun () ->
            Lfm_agent.Service.scoped ~manifest:r.manifest ~par ~root r.files)
    | Check query ->
        if query = Hook then (
          List.iter named r.files;
          S.tool sessions r id);
        let goal = !serial in
        let complete () =
          let v, s = Option.get !current in
          let name = S.place sessions r.files in
          let answer printed = S.answer sessions id ~name ~ms:v.Lfm_agent.Verdict.ms ~printed in
          match query with
          | Hook -> R.Feedback (Prof.stage "feedback" (fun () -> answer false))
          | Gate -> R.Feedback (S.gate sessions id name)
          | Compile ->
              S.compiled sessions r.session;
              if r.session <> None then ignore (answer true);
              (* No compile runs until this answer is made: the output stays as it was published. *)
              let s =
                match s.published with
                | dir :: _ when r.manifest ->
                    { s with files = [ (dir, Lfm_compile.Compile.files_of ~par dir) ] }
                | _ -> s
              in
              R.Report (v, Lfm_agent.Details.encode s)
          | Wait -> R.Report (v, `Null)
          | Pre -> assert false
        in
        let done_ () = !installed >= goal && !last = day () && not !compiling in
        if done_ () then complete ()
        else
          let request = (id, r.files) in
          waiting := request :: !waiting;
          priorities ();
          Eio.Condition.broadcast work;
          Fun.protect ~finally:(fun () ->
              waiting := List.filter (( != ) request) !waiting;
              priorities ())
          @@ fun () ->
          Eio.Condition.loop_no_mutex ready (fun () ->
              if done_ () then Some (complete ())
              else
                match !active with
                | Some (schedule, n, _)
                  when n >= goal && query = Hook && (not r.printed)
                       && Schedule.cancelled schedule = [] ->
                    Option.map
                      (fun text -> R.Feedback text)
                      (List.find_map (fun offer -> offer id) !candidates)
                | _ -> None)
    | _ -> assert false
  in
  Eio.Fiber.fork_daemon ~sw (fun () ->
      try
        Watch_sync.pump watcher ~clock ~consume:(fun () ->
            drain ();
            if !pending <> [] || !full then Eio.Condition.broadcast work);
        `Stop_daemon
      with End_of_file -> `Stop_daemon);
  Eio.Fiber.fork_daemon ~sw (fun () ->
      try
        while true do
          Eio.Condition.loop_no_mutex work (fun () ->
              if !current = None || !full || !pending <> [] || !last <> day () then Some ()
              else None);
          Prof.stage "live run" refresh;
          Eio.Fiber.yield ()
        done;
        `Stop_daemon
      with End_of_file -> `Stop_daemon);
  Eio.Fiber.fork_daemon ~sw (fun () ->
      while true do
        wake_at_midnight clock work
      done;
      `Stop_daemon);
  (check, exclusive)

let run ~share ~par ~root ~sessions ~control ~sw ~clock ~slots ~socket ~skip ~compiling ~browsers
    ~install w =
  let check, exclusive =
    start ~share ~par ~root ~sessions ~control ~sw ~clock ~skip ~compiling ~browsers ~install
      (Option.map Watch_sync.source w)
  in
  Control.serve control ~sw ~clock ~slots ~socket ~check ~exclusive;
  Control.await control

let%test "the idle loop wakes for the next UTC day, including after a long resume" =
  Eio_main.run @@ fun _ ->
  let module Clock = struct
    type t = float ref
    type time = float

    let now t = !t

    let sleep_until t deadline =
      Eio.Fiber.yield ();
      if deadline <> 86400. then failwith "midnight";
      t := deadline +. (2. *. 86400.)
  end in
  let clock = Eio.Resource.T (ref 86399.75, Eio.Time.Pi.clock (module Clock)) in
  let work = Eio.Condition.create () in
  let last = day clock and woke = ref false in
  Eio.Fiber.both
    (fun () ->
      Eio.Condition.await_no_mutex work;
      woke := true)
    (fun () -> wake_at_midnight clock work);
  !woke && last = 0 && day clock = 3

let%test "named saves, watcher events and discovery agree on editor debris and near names" =
  Lfm_testkit.with_temp_dir "lfm-temp" @@ fun root ->
  let file = Filename.concat root in
  let state = file ".lfm" in
  let hidden = [ "page.swp"; "page.html~"; ".#lock" ] in
  let real = [ "page.swp2"; "page~.html"; "a.#lock" ] in
  List.iter (fun f -> Fs.write_atomic (file f) "test") (hidden @ real);
  let entries = Option.get (Lfm_compile.Project.fs.list root) in
  let agrees expected f =
    let path = file f in
    let named prior = named_change ~root ~state ~prior path in
    List.exists (fun (e : Lfm_site.Discover.entry) -> e.name = f) entries = expected
    && (not (editor_file path)) = expected
    && named None = expected
    && not (named (Some (Fs.stamp path)))
  in
  List.for_all (agrees false) hidden
  && List.for_all (agrees true) real
  && not (named_change ~root ~state ~prior:None (file ".lfm/lock"))

let%test "a child rename keeps the watch, losing or replacing the site root ends it" =
  Lfm_testkit.with_temp_dir "lfm-root" @@ fun parent ->
  let root = Filename.concat parent "site" in
  let path = Filename.concat root in
  Fs.mkdir_p (path "before");
  let identity = Fs.identity root in
  Unix.rename (path "before") (path "after");
  let child = same_root root identity in
  Unix.rename root (root ^ "-moved");
  let gone = not (same_root root identity) in
  Fs.mkdir_p root;
  child && gone && not (same_root root identity)

(* Exercise the real check, schedule and installation with a watcher that
   has delivered nothing. A synthetic timeout never waits for a wall clock. *)
let%fixture with_watcher mode f =
  Lfm_testkit.with_temp_dir "lfm-missed" @@ fun d ->
  Lfm_agent.State.with_base (Filename.concat d "state") @@ fun () ->
  let root = Filename.concat (Unix.realpath d) "site" in
  let file = Filename.concat root in
  Fs.mkdir_p (file ".lfm");
  Fs.write_atomic (file "lfm.json")
    {|{"title":"Test","language":"en","url":"https://example.com/"}|};
  let write key = Fs.write_atomic (file "page.html") ("<main>{{ " ^ key ^ " }}</main>") in
  write "before";
  Fun.protect ~finally:(fun () -> Stage.forget root) @@ fun () ->
  Eio_main.run @@ fun _ ->
  Eio.Switch.run @@ fun sw ->
  let ready, send = Unix.pipe ~cloexec:true () in
  Eio.Switch.on_release sw (fun () ->
      Unix.close ready;
      Unix.close send);
  let cookies = ref 0 in
  let source : Watch_sync.source =
    {
      ready;
      drain = (fun () -> Ok []);
      cookie =
        (fun _ wait ->
          incr cookies;
          wait ());
    }
  in
  let module Clock = struct
    type t = unit
    type time = float

    let now () = 0.

    let sleep_until () deadline =
      if deadline = 86400. then Eio.Fiber.await_cancel () else assert (deadline = 2.)
  end in
  let clock = Eio.Resource.T ((), Eio.Time.Pi.clock (module Clock)) in
  let control = Control.create ~root ~url:"" ~mode Control.Terminal in
  let sessions = S.create ~root ~url:"" in
  let changed = ref [] in
  let install ~first:_ ~writes ~products:_ _ _ _ = changed := List.map W.file writes in
  let check, _ =
    start ~share:(Share.create ~sw) ~par:Lfm_par.sequential ~root ~sessions ~control ~sw ~clock
      ~skip:[] ~compiling:(ref true) ~browsers:(Atomic.make []) ~install (Some source)
  in
  let session = "test" in
  let call ?(files = []) action = check (R.request ~session ~files (Check action)) in
  f file write call cookies changed

let%fixture missed mode =
  with_watcher mode @@ fun file write call cookies changed ->
  let sees key =
    match call Compile with
    | R.Report (v, _) ->
        List.exists (fun (d : Diagnostic.t) -> Text.contains d.message key) v.findings
    | _ -> false
  in
  let edit i =
    ignore (call Pre);
    let key = "missed" ^ string_of_int i in
    write key;
    let files = if mode = R.Rescan && i = 2 then [ file "unrelated" ] else [] in
    let answer = call ~files Hook in
    (match answer with R.Feedback text -> Text.contains text key | _ -> false)
    && List.mem (file "page.html") !changed
    && sees key
  in
  sees "before" && edit 1 && edit 2 && !cookies = if mode = Events then 5 else 0

let%test
    "cookie timeout rechecks recorded reads and attributes the shell write [budget 1000ms: five \
     live checks]" =
  missed R.Events

let%test
    "network checks always recheck disk, even with an unrelated name [budget 1000ms: seven live \
     checks]" =
  missed (Watch_sync.mode "nfs")

let%test
    "live scope matches cold through the report wire and leaves the whole verdict intact [budget \
     1500ms: live page and scoped PDF builds]" =
  with_watcher R.Events @@ fun file _ call cookies _ ->
  let module C = Lfm_compile.Compile in
  let module Details = Lfm_agent.Details in
  Fs.write_atomic (file "lfm.json")
    {|{"title":"Test","language":"en","url":"https://example.com/","seller":{"name":"Fox"},"deliverables":{"printable":{"papers":["a4"],"path":"q7m2xk9vbp4tw8rn"}}}|};
  let target = file "deliverables/printable" in
  Fs.write_atomic
    (Filename.concat target "printable.html")
    "<section><h1>Test</h1><p>Write here.</p></section>";
  let whole () =
    match call Compile with
    | R.Report (v, _) ->
        v.pages = 1
        && List.exists (fun (d : Diagnostic.t) -> Text.contains d.message "before") v.findings
    | _ -> false
  in
  let same () =
    let cold = C.targets [ target ] in
    match call ~files:[ target ] Compile with
    | R.Report (v, json) ->
        Details.decode v json = Some cold
        && cold.pages = 0 && cold.published <> []
        && List.length cold.deliverables = 1
    | _ -> false
  in
  whole () && same () && whole () && !cookies = 3
