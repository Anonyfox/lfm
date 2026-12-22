open Lfm_base

external subscribe : unit -> int = "lfm_pressure"
external descriptor : int -> Unix.file_descr = "%identity"
external drain : Unix.file_descr -> unit = "lfm_pressure_drain"
external stop : Unix.file_descr -> unit = "lfm_pressure_stop"

let watch ~sw ~slots signal =
  let n = subscribe () in
  if n >= 0 then (
    let fd = descriptor n in
    Eio.Switch.on_release sw (fun () -> stop fd);
    Eio.Fiber.fork_daemon ~sw (fun () ->
        Sockets.with_fd slots fd @@ fun low ->
        while true do
          Eio_unix.await_readable low;
          drain low;
          signal ()
        done;
        `Stop_daemon))

(* Wake once after a burst. Pressure also drops the replaceable native
   memos, without waiting for the end of a long run. *)
let start ~sw ~slots ~clock ~compiling ~par frames =
  let wake = Eio.Condition.create () and generation = ref 0 and pressure = ref false in
  let signal () =
    incr generation;
    Eio.Condition.broadcast wake
  in
  watch ~sw ~slots (fun () ->
      pressure := true;
      signal ());
  let purge force =
    Eio_unix.run_in_systhread (fun () ->
        Lfm_par.background Lfm_par.sequential (fun _ ->
            Prof.count "SVG memo bytes"
              (Prof.stage "native purge" (fun () -> Lfm_native.collect force))))
  in
  Eio.Fiber.fork_daemon ~sw (fun () ->
      let rec loop last =
        Eio.Condition.loop_no_mutex wake (fun () -> if last = !generation then None else Some ());
        let now = !generation and force = !pressure in
        pressure := false;
        if force || not !compiling then purge force;
        let quiet () = now = !generation && (not !compiling) && Frames_view.idle frames in
        if force then Prof.stage "pressure GC" (if quiet () then Gc.compact else Gc.major)
        else if quiet () then (
          Eio.Fiber.first
            (fun () -> if now = !generation then Eio.Condition.await_no_mutex wake)
            (fun () -> Eio.Time.sleep clock 2.);
          if quiet () then (
            Lfm_par.rest par;
            purge false;
            Prof.stage "idle major" Gc.major;
            Eio.Fiber.yield ();
            if quiet () then Prof.stage "idle major" Gc.major));
        loop now
      in
      loop 0);
  signal
