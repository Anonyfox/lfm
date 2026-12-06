(* Stage timings for working on lfm itself: LFM_PROFILE=1 prints each stage's wall time to stderr.
   Never part of a report; off, it costs one branch per stage. *)
let on = Sys.getenv_opt "LFM_PROFILE" = Some "1"

let stage name f =
  if not on then f ()
  else
    let t = Unix.gettimeofday () in
    let r = f () in
    Printf.eprintf "  %-22s %7.2f ms\n%!" name ((Unix.gettimeofday () -. t) *. 1000.);
    r

let count name n = if on then Printf.eprintf "  %-22s %7d\n%!" name n
