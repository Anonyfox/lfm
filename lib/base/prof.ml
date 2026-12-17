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
let lock = Mutex.create ()

(* Tallies: one table per domain, so timing a call takes no lock (a shared one made ten domains
   queue on it, and timed the queue); the report adds them up. *)
let tables : (string, float ref * int ref) Hashtbl.t list ref = ref []

let table =
  Domain.DLS.new_key (fun () ->
      let t = Hashtbl.create 64 in
      Mutex.protect lock (fun () -> tables := t :: !tables);
      t)

(* What LFM_MEMPROF found, printed with the report (set below when it is on). *)
let allocation = ref ignore

(* Allocation samples include temporary work. At shutdown also measure the
   actual retained graph, including each memo's shared inputs only once in the total. *)
let memory = Sys.getenv_opt "LFM_MEMPROF" = Some "1"
let roots = ref []

let retain stage =
  if memory then
    let stack = Printexc.get_callstack 8 in
    let name =
      match Printexc.backtrace_slots stack with
      | None -> "?"
      | Some frames ->
          Array.to_list frames
          |> List.find_map (fun slot ->
              match Printexc.Slot.location slot with
              | Some l when not (List.mem l.filename [ "lib/base/prof.ml"; "lib/base/stage.ml" ]) ->
                  Some (Printf.sprintf "%s:%d" l.filename l.line_number)
              | _ -> None)
          |> Option.value ~default:"?"
    in
    roots := (name, Obj.repr stage) :: !roots

let documents = ref []

let document doc =
  if memory then (
    let item = Weak.create 1 in
    Weak.set item 0 (Some (Obj.repr doc));
    Mutex.protect lock (fun () -> documents := item :: !documents))

let report () =
  if memory then (
    Gc.full_major ();
    let mib words = float words *. float (Sys.word_size / 8) /. 1048576. in
    Printf.eprintf "  style documents alive %d of %d, major heap %.1f MiB\n"
      (List.length (List.filter (fun w -> Weak.check w 0) !documents))
      (List.length !documents) (mib (Gc.stat ()).heap_words);
    let size root = mib (Obj.reachable_words root) in
    Printf.eprintf "  live OCaml %.1f MiB, stages %.1f MiB (shared inputs counted once)\n"
      (mib (Gc.stat ()).live_words)
      (size (Obj.repr !roots));
    List.iter
      (fun (name, root) ->
        let n = size root in
        if n >= 0.1 then Printf.eprintf "    retained %6.1f MiB  %s\n" n name)
      !roots);

  !allocation ();
  (if on then
     let g = Gc.quick_stat () in
     Printf.eprintf
       "  gc: %d minor, %d major collections; words: %.0fM minor, %.0fM promoted, %.0fM major \
        (%.0fM direct)\n"
       g.minor_collections g.major_collections (g.minor_words /. 1e6) (g.promoted_words /. 1e6)
       (g.major_words /. 1e6)
       ((g.major_words -. g.promoted_words) /. 1e6));
  let totals = Hashtbl.create 64 in
  List.iter
    (Hashtbl.iter (fun k (t, n) ->
         let t', n' = Option.value (Hashtbl.find_opt totals k) ~default:(0., 0) in
         Hashtbl.replace totals k (t' +. !t, n' + !n)))
    (Mutex.protect lock (fun () -> !tables));
  let l = Hashtbl.fold (fun k (t, n) acc -> (k, t, n) :: acc) totals [] in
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
      let totals = Domain.DLS.get table in
      match Hashtbl.find_opt totals name with
      | Some (s, n) ->
          s := !s +. d;
          incr n
      | None -> Hashtbl.replace totals name (ref d, ref 1)
    in
    Fun.protect ~finally:finish f

(* LFM_MEMPROF=1: where allocation happens, sampled (one word in 10,000) on every domain started
   after this module loads, printed with the report by the allocating function and the first
   caller in another file. Minor allocation fills the minor heaps; large blocks go to the major
   heap, whose collection slices also run at minor collections. Either way the collections stop
   every domain, so allocation is what parallel phases pay for. *)
let () =
  if memory then (
    let minor : (string, int ref) Hashtbl.t = Hashtbl.create 1024
    and major : (string, int ref) Hashtbl.t = Hashtbl.create 256 in
    let m = Mutex.create () in
    let frame slot =
      match Printexc.Slot.location slot with
      | Some l -> Printf.sprintf "%s:%d" l.filename l.line_number
      | None -> "?"
    in
    let file s = match Printexc.Slot.location s with Some l -> l.filename | None -> "" in
    let note table (info : Gc.Memprof.allocation) =
      let slots = match Printexc.backtrace_slots info.callstack with Some s -> s | None -> [||] in
      (* lfm's own frames (the standard library's are left out). *)
      let own =
        Array.to_list slots |> List.filter (fun s -> String.starts_with ~prefix:"lib/" (file s))
      in
      let key =
        match own with
        | a :: rest -> (
            match List.find_opt (fun s -> file s <> file a) rest with
            | Some b -> frame a ^ " < " ^ frame b
            | None -> frame a)
        | [] -> "?"
      in
      Mutex.protect m (fun () ->
          match Hashtbl.find_opt table key with
          | Some n -> n := !n + info.n_samples
          | None -> Hashtbl.replace table key (ref info.n_samples));
      None
    in
    let tracker =
      { Gc.Memprof.null_tracker with alloc_minor = note minor; alloc_major = note major }
    in
    ignore (Gc.Memprof.start ~sampling_rate:1e-4 ~callstack_size:24 tracker);
    let print title table top =
      let l = Hashtbl.fold (fun k n acc -> (k, !n) :: acc) table [] in
      let total = List.fold_left (fun a (_, n) -> a + n) 0 l in
      Printf.eprintf "  %s, sampled: about %d MB\n" title (total * 8 / 100);
      List.iteri
        (fun i (k, n) ->
          if i < top then
            Printf.eprintf "    %5.1f%%  %s\n" (100. *. float n /. float (max 1 total)) k)
        (List.sort (fun (_, a) (_, b) -> compare b a) l);
      let files = Hashtbl.create 64 in
      List.iter
        (fun (k, n) ->
          let f = match String.index_opt k ':' with Some i -> String.sub k 0 i | None -> k in
          Hashtbl.replace files f (n + Option.value ~default:0 (Hashtbl.find_opt files f)))
        l;
      Printf.eprintf "    by file:\n";
      List.iteri
        (fun i (f, n) ->
          if i < top / 2 then
            Printf.eprintf "    %5.1f%%  %s\n" (100. *. float n /. float (max 1 total)) f)
        (List.sort
           (fun (_, a) (_, b) -> compare b a)
           (Hashtbl.fold (fun f n acc -> (f, n) :: acc) files []))
    in
    allocation :=
      fun () ->
        print "minor heap allocation" minor 40;
        print "major heap allocation" major 20;
        flush stderr)
