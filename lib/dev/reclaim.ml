open Lfm_base

(* Wake once after a burst. Purge on completion and again after the last
   painting. No recurring timer, and the request never waits for a purge. *)
let start ~sw ~clock ~compiling frames =
  let wake = Eio.Condition.create () and generation = ref 0 in
  let purge () =
    Eio_unix.run_in_systhread (fun () ->
        Lfm_par.background Lfm_par.sequential (fun _ ->
            Prof.count "SVG memo bytes" (Prof.stage "native purge" Lfm_native.collect)))
  in
  Eio.Fiber.fork_daemon ~sw (fun () ->
      let rec loop last =
        Eio.Condition.loop_no_mutex wake (fun () -> if last = !generation then None else Some ());
        let now = !generation in
        if not !compiling then purge ();
        let quiet () = now = !generation && (not !compiling) && Frames_view.idle frames in
        if quiet () then (
          Eio.Fiber.first
            (fun () -> if now = !generation then Eio.Condition.await_no_mutex wake)
            (fun () -> Eio.Time.sleep clock 2.);
          if quiet () then (
            purge ();
            (* Finish the current cycle and the one that can see the dropped
               documents. Yield between them. Forced compaction took 200 ms. *)
            Prof.stage "idle major" Gc.major;
            Eio.Fiber.yield ();
            if quiet () then Prof.stage "idle major" Gc.major));
        loop now
      in
      loop 0);
  fun () ->
    incr generation;
    Eio.Condition.broadcast wake
