(* Timings for working on lfm itself: LFM_PROFILE=1 prints each stage's wall time to stderr, and the
   tallies at exit. Never part of a report; off, it costs one branch per call. *)
let on = Sys.getenv_opt "LFM_PROFILE" = Some "1"

let stage name f =
  if not on then f ()
  else
    let t = Unix.gettimeofday () in
    let r = f () in
    Printf.eprintf "  %-22s %7.2f ms\n%!" name ((Unix.gettimeofday () -. t) *. 1000.);
    r

let count name n = if on then Printf.eprintf "  %-22s %7d\n%!" name n
let totals : (string, float ref * int ref) Hashtbl.t = Hashtbl.create 64
let lock = Mutex.create ()

let report () =
  let l = Hashtbl.fold (fun k (t, n) acc -> (k, !t, !n) :: acc) totals [] in
  if l <> [] then (
    Printf.eprintf "  tallies (summed over domains):\n";
    List.iter
      (fun (k, t, n) -> Printf.eprintf "    %-30s %8.2f ms %7d calls\n" k (t *. 1000.) n)
      (List.sort (fun (_, a, _) (_, b, _) -> compare b a) l);
    flush stderr)

let tally name f =
  if not on then f ()
  else
    let t = Unix.gettimeofday () in
    let finish () =
      let d = Unix.gettimeofday () -. t in
      Mutex.protect lock (fun () ->
          match Hashtbl.find_opt totals name with
          | Some (s, n) ->
              s := !s +. d;
              incr n
          | None -> Hashtbl.replace totals name (ref d, ref 1))
    in
    Fun.protect ~finally:finish f
