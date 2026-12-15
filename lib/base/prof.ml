(* Timings for working on lfm itself: LFM_PROFILE=1 prints each stage's wall time to stderr, and the
   tallies at exit. Never part of a report; off, it costs one branch per call. *)
let on = Sys.getenv_opt "LFM_PROFILE" = Some "1"

let stage name f =
  if not on then f ()
  else
    let t = Unix.gettimeofday () and gc = (Gc.quick_stat ()).minor_collections in
    let r = f () in
    (* Minor collections stop every domain: how many a stage caused says what its allocation
       costs the others. *)
    Printf.eprintf "  %-22s %7.2f ms %6d minor GCs\n%!" name
      ((Unix.gettimeofday () -. t) *. 1000.)
      ((Gc.quick_stat ()).minor_collections - gc);
    r

let count name n = if on then Printf.eprintf "  %-22s %7d\n%!" name n
let totals : (string, float ref * int ref) Hashtbl.t = Hashtbl.create 64
let lock = Mutex.create ()

(* What LFM_MEMPROF found, printed with the report (set below when it is on). *)
let allocation = ref ignore

let report () =
  !allocation ();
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

(* LFM_MEMPROF=1: where allocation happens, sampled (one word in 10,000) on every domain started
   after this module loads, printed with the report by the function that allocated, its caller beside it.
   Allocation is what makes minor collections, which stop every domain. *)
let () =
  if Sys.getenv_opt "LFM_MEMPROF" = Some "1" then (
    let sites : (string, int ref) Hashtbl.t = Hashtbl.create 1024 in
    let m = Mutex.create () in
    let frame slot =
      match Printexc.Slot.location slot with
      | Some l -> Printf.sprintf "%s:%d" l.filename l.line_number
      | None -> "?"
    in
    let major = Atomic.make 0 in
    let note (info : Gc.Memprof.allocation) =
      let slots = match Printexc.backtrace_slots info.callstack with Some s -> s | None -> [||] in
      (* The first two of lfm's own frames (the standard library's are left out). *)
      let own =
        Array.to_list slots
        |> List.filter (fun s ->
            match Printexc.Slot.location s with
            | Some l -> String.starts_with ~prefix:"lib/" l.filename
            | None -> false)
      in
      (* The allocating frame, and the first caller in another file: who asked for it. *)
      let file s = match Printexc.Slot.location s with Some l -> l.filename | None -> "" in
      let key =
        match own with
        | a :: rest -> (
            match List.find_opt (fun s -> file s <> file a) rest with
            | Some b -> frame a ^ " < " ^ frame b
            | None -> frame a)
        | [] -> "?"
      in
      Mutex.protect m (fun () ->
          match Hashtbl.find_opt sites key with
          | Some n -> n := !n + info.n_samples
          | None -> Hashtbl.replace sites key (ref info.n_samples));
      None
    in
    (* The minor heap's allocation, by site: what makes the collections that stop every domain.
       Large blocks go to the major heap directly; they are counted apart. *)
    let tracker =
      {
        Gc.Memprof.null_tracker with
        alloc_minor = note;
        alloc_major =
          (fun info ->
            ignore (Atomic.fetch_and_add major info.n_samples);
            None);
      }
    in
    ignore (Gc.Memprof.start ~sampling_rate:1e-4 ~callstack_size:24 tracker);
    allocation :=
      fun () ->
        let l = Hashtbl.fold (fun k n acc -> (k, !n) :: acc) sites [] in
        let total = List.fold_left (fun a (_, n) -> a + n) 0 l in
        Printf.eprintf
          "  minor allocation, sampled (%d samples, about %d MB; %d MB more on the major heap):\n"
          total
          (total * 8 / 100)
          (Atomic.get major * 8 / 100);
        List.iteri
          (fun i (k, n) ->
            if i < 40 then Printf.eprintf "    %5.1f%%  %s\n" (100. *. float n /. float total) k)
          (List.sort (fun (_, a) (_, b) -> compare b a) l);
        (* And by the file of the allocating function. *)
        let files = Hashtbl.create 64 in
        List.iter
          (fun (k, n) ->
            let f = match String.index_opt k ':' with Some i -> String.sub k 0 i | None -> k in
            Hashtbl.replace files f (n + Option.value ~default:0 (Hashtbl.find_opt files f)))
          l;
        Printf.eprintf "  by file:\n";
        List.iteri
          (fun i (f, n) ->
            if i < 25 then Printf.eprintf "    %5.1f%%  %s\n" (100. *. float n /. float total) f)
          (List.sort
             (fun (_, a) (_, b) -> compare b a)
             (Hashtbl.fold (fun f n acc -> (f, n) :: acc) files []));
        flush stderr)
