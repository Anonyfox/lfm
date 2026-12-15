open Lfm_base
module R = Lfm_agent.Rpc
module Watch = Lfm_native.Watch
module S = Lfm_agent.Sessions
module W = Lfm_agent.Windows
module Impact = Lfm_agent.Impact
module Schedule = Lfm_compile.Schedule

(* Only the event loop changes the queue. Workers see immutable snapshots
   of priorities and cancellations, and send findings back to the loop. *)
let run ~share ~par ~root ~sessions ~control ~sw ~clock ~slots ~socket ~skip ~compiling ~browsers
    ~install w =
  let identity = Fs.identity root in
  let mutex = Eio.Mutex.create () in
  let exclusive f = Eio.Mutex.use_rw ~protect:true mutex f in
  let state = Filename.concat root ".lfm" in
  let images = Filename.concat state "img" in
  let rendered = ref None in
  let pending = ref [] and generated = ref [] and current = ref None in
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
  let day () = int_of_float (Unix.gettimeofday () /. 86400.) in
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
  let drain () =
    match Watch.drain w with
    | Error why ->
        Control.stop control 1;
        failwith why
    | Ok paths ->
        if Fs.identity root <> identity then (
          Control.stop control 0;
          raise End_of_file);
        let internal, paths = List.partition (Fs.is_under ~dir:state) paths in
        generated := List.rev_append (List.filter (Fs.is_under ~dir:images) internal) !generated;
        List.iter
          (fun path ->
            if not (Fs.temporary (Filename.basename path)) then
              (* A named post-tool stat can beat this very event. *)
              match Hashtbl.find_opt anticipated path with
              | Some saved ->
                  Hashtbl.remove anticipated path;
                  if saved <> fingerprint path then observe path
              | None -> observe path)
          paths
  in
  let named file =
    let prior = match Hashtbl.find_opt changed file with None -> S.stamp sessions file | s -> s in
    if
      Fs.is_under ~dir:root file
      && (not (Fs.is_under ~dir:state file))
      && prior <> Some (Fs.stamp file)
    then (
      Hashtbl.replace anticipated file (fingerprint file);
      observe file)
  in
  let refresh () =
    exclusive @@ fun () ->
    drain ();
    let first = !current = None in
    let writes = List.rev !pending in
    let internal = !generated in
    let changes = List.rev_append (List.map W.file writes) internal in
    pending := [];
    generated := [];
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
        generated := List.rev_append internal !generated
  in
  let check (r : R.request) =
    let id = Option.value ~default:"" r.session in
    match r.action with
    | End ->
        S.leave sessions id;
        R.Feedback ""
    | Check Pre ->
        drain ();
        S.tool sessions r id;
        Eio.Condition.broadcast work;
        R.Feedback ""
    | Check query ->
        if r.files = [] && !current <> None && query <> Wait then Eio.Time.sleep clock 0.02;
        drain ();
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
  Control.serve control ~sw ~clock ~slots ~socket ~check ~exclusive;
  Eio.Fiber.fork_daemon ~sw (fun () ->
      try
        while true do
          Eio_unix.await_readable (Watch.ready w);
          Eio.Time.sleep clock 0.012;
          drain ();
          if !pending <> [] then Eio.Condition.broadcast work
        done;
        `Stop_daemon
      with End_of_file -> `Stop_daemon);
  Eio.Fiber.fork_daemon ~sw (fun () ->
      try
        while true do
          Eio.Condition.loop_no_mutex work (fun () ->
              if !current = None || !pending <> [] || !last <> day () then Some () else None);
          Prof.stage "live run" refresh;
          Eio.Fiber.yield ()
        done;
        `Stop_daemon
      with End_of_file -> `Stop_daemon);
  Eio.Fiber.fork_daemon ~sw (fun () ->
      while true do
        Eio.Time.sleep_until clock (float (day () + 1) *. 86400.);
        Eio.Condition.broadcast work
      done;
      `Stop_daemon);
  Control.await control
