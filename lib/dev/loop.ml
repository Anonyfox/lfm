open Lfm_base
module R = Lfm_agent.Rpc
module Watch = Lfm_native.Watch
module S = Lfm_agent.Sessions

let run ~par ~root ~url ~control ~sw ~clock ~slots ~socket ~skip ~compiling ~output ~published
    ~existing ~install w =
  let identity = Fs.identity root in
  let mutex = Eio.Mutex.create () in
  let exclusive f = Eio.Mutex.use_rw ~protect:true mutex f in
  let state = Filename.concat root ".lfm" in
  let images = Filename.concat state "img" in
  let sessions = S.create ~root ~url in
  let pending = ref [] and generated = ref [] and current = ref None in
  (* Workers report errors to the event loop. Their run continues after
     the first answer, even if the hook closes its connection. *)
  let events = Eio.Stream.create max_int and ready = Eio.Condition.create () in
  let running = ref 0 and candidates = ref [] in
  Eio.Fiber.fork_daemon ~sw (fun () ->
      while true do
        let run, check, d, left = Eio.Stream.take events in
        if run = !running then
          Option.iter
            (fun offer ->
              candidates := offer :: !candidates;
              Eio.Condition.broadcast ready)
            (check d left)
      done;
      `Stop_daemon);
  let day () = int_of_float (Unix.gettimeofday () /. 86400.) in
  let last = ref (day ()) in
  let changed = Hashtbl.create 32 in
  let observe path =
    Hashtbl.replace changed path (Fs.stamp path);
    pending := S.observe sessions path :: !pending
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
          (fun path -> if not (Fs.temporary (Filename.basename path)) then observe path)
          paths
  in
  let named file =
    let prior = match Hashtbl.find_opt changed file with None -> S.stamp sessions file | s -> s in
    if
      Fs.is_under ~dir:root file
      && (not (Fs.is_under ~dir:state file))
      && prior <> Some (Fs.stamp file)
    then observe file
  in
  let refresh () =
    exclusive @@ fun () ->
    drain ();
    if !current = None || !pending <> [] || !last <> day () then (
      let first = !current = None in
      let writes = List.rev !pending in
      let paths = List.map Lfm_agent.Windows.file writes in
      let changes = List.rev_append paths !generated in
      pending := [];
      generated := [];
      last := day ();
      incr running;
      let run = !running in
      let previous = S.graph sessions in
      let check = S.early sessions writes in
      let early d left =
        if left > 0 && writes <> [] then Eio.Stream.add events (run, check, d, left)
      in
      let compile par =
        let trace = Stage.trace ~early in
        let snapshot = Snapshot.events ~root ~skip changes in
        let after = ref None in
        let on_publish outputs = after := Some (published outputs) in
        let project, v, s = Lfm_agent.Service.live ~trace ~par ~snapshot ~on_publish root in
        let served = match !after with None when first -> Some (existing output) | a -> a in
        let graph =
          Prof.stage "dependencies" (fun () -> Lfm_agent.Impact.create ?previous root project trace)
        in
        (project, v, s, served, graph)
      in
      compiling := true;
      let foreground = first || Control.foreground control in
      let project, v, s, after, graph =
        Eio_unix.run_in_systhread (fun () ->
            if foreground then compile par else Lfm_par.background par compile)
      in
      incr running;
      candidates := [];
      Prof.stage "ownership" (fun () -> S.update sessions graph writes s);
      compiling := false;
      current := Some (v, s);
      install ~first ~paths project v after)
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
        R.Feedback ""
    | Check query ->
        if r.files = [] && !current <> None && query <> Wait then Eio.Time.sleep clock 0.02;
        drain ();
        if query = Hook then (
          List.iter named r.files;
          S.tool sessions r id);
        let complete () =
          let v, s = Option.get !current in
          let name = S.place sessions r.files in
          let answer printed = S.answer sessions id ~name ~ms:v.Lfm_agent.Verdict.ms ~printed in
          match query with
          | Hook -> R.Feedback (answer false)
          | Gate -> R.Feedback (S.gate sessions id name)
          | Compile ->
              S.compiled sessions r.session;
              if r.session <> None then ignore (answer true);
              R.Report (v, Lfm_agent.Details.encode s)
          | Wait -> R.Report (v, `Null)
          | Pre -> assert false
        in
        if !pending = [] && (not !compiling) && !current <> None && !last = day () then complete ()
        else if query <> Hook || r.printed then (
          refresh ();
          complete ())
        else
          let finished = ref false in
          let minimum = !running + if !pending = [] then 0 else 1 in
          Eio.Fiber.fork_daemon ~sw (fun () ->
              refresh ();
              finished := true;
              Eio.Condition.broadcast ready;
              `Stop_daemon);
          Eio.Condition.loop_no_mutex ready (fun () ->
              if !finished then Some (complete ())
              else if !running < minimum then None
              else
                Option.map
                  (fun text -> R.Feedback text)
                  (List.find_map (fun offer -> offer id) !candidates))
    | _ -> assert false
  in
  Control.serve control ~sw ~clock ~slots ~socket ~check ~exclusive;
  Eio.Fiber.fork_daemon ~sw (fun () ->
      let rec loop () =
        Eio_unix.await_readable (Watch.ready w);
        Eio.Time.sleep clock 0.012;
        refresh ();
        loop ()
      in
      try
        refresh ();
        loop ()
      with End_of_file -> `Stop_daemon);
  Eio.Fiber.fork_daemon ~sw (fun () ->
      let rec midnight () =
        Eio.Time.sleep_until clock (float (day () + 1) *. 86400.);
        refresh ();
        midnight ()
      in
      midnight ());
  Control.await control
