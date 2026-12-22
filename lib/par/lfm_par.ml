(* Parallel work for a compile (section 10): a pool of domains, started the first time a map is
   worth it, beside the main domain, which takes part in every map. *)

(* The pool: workers wait for jobs on one queue; [stop] ends those started with it once the queue is
   empty. The lock holds for every field. *)
type pool = {
  jobs : (unit -> unit) Queue.t;
  lock : Mutex.t;
  ready : Condition.t;
  mutable stop : bool ref;
  mutable domains : unit Domain.t list;
}

type t = Sequential | Pool of { pool : pool Lazy.t; workers : int; utility : bool }

external priority : bool -> bool = "lfm_background"

let utility f =
  ignore (priority true);
  Fun.protect ~finally:(fun () -> ignore (priority false)) f

let sequential = Sequential

(* A job from the queue, if any: the main domain helps with these while it waits. *)
let take p = Mutex.protect p.lock (fun () -> Queue.take_opt p.jobs)

let rec work p stop =
  let job =
    Mutex.protect p.lock (fun () ->
        while Queue.is_empty p.jobs && not !stop do
          Condition.wait p.ready p.lock
        done;
        Queue.take_opt p.jobs)
  in
  match job with
  | Some j ->
      j ();
      work p stop
  | None -> ()

let start () =
  {
    jobs = Queue.create ();
    lock = Mutex.create ();
    ready = Condition.create ();
    stop = ref false;
    domains = [];
  }

(* A dev starting under contention need not create domains for cores
   another site holds. Add them only when a later map can use them. Each worker's minor heap is the
   main domain's size: at the runtime's default a worker filled its own four times as often, and
   each time every domain stopped; that was a quarter of a 150-page site's CPU time (2026-12-21).
   Setting it costs one collection per worker, as it starts. *)
let grow p workers =
  Mutex.protect p.lock @@ fun () ->
  let stop = p.stop in
  for _ = List.length p.domains + 1 to workers do
    p.domains <-
      Domain.spawn (fun () ->
          Gc.set { (Gc.get ()) with minor_heap_size = 1 lsl 20 };
          work p stop)
      :: p.domains
  done

(* Ends the workers there are. A map that comes meanwhile starts its own. *)
let finish p =
  let ended =
    Mutex.protect p.lock (fun () ->
        let ended = p.domains in
        p.stop := true;
        p.stop <- ref false;
        p.domains <- [];
        Condition.broadcast p.ready;
        ended)
  in
  List.iter Domain.join ended

let rest = function
  | Pool { pool; _ } when Lazy.is_val pool -> finish (Lazy.force pool)
  | Pool _ | Sequential -> ()

let run ?domains f =
  (* LFM_DOMAINS caps the domains, for measuring and for checking that output never depends on
     scheduling; by default every core works. *)
  let cores = Domain.recommended_domain_count () in
  let wanted =
    match domains with
    | Some n -> max 1 n
    | None -> (
        match Option.bind (Sys.getenv_opt "LFM_DOMAINS") int_of_string_opt with
        | Some n when n >= 1 -> min n cores
        | _ -> cores)
  in
  let workers = max 0 (wanted - 1) in
  (* Rendering allocates many short-lived nodes, and every minor collection pauses all domains: the
     main domain gets a 1M-word minor heap (8 MB), and so does each worker as it starts ([grow]). *)
  Gc.set { (Gc.get ()) with minor_heap_size = 1 lsl 20 };
  if workers = 0 then f Sequential
  else
    (* Domains start on the first map that needs them: a run that never does pays nothing. Maps
       are only called from the main domain, so forcing the lazy value is never contended. *)
    let pool = lazy (start ()) in
    Fun.protect
      ~finally:(fun () -> if Lazy.is_val pool then finish (Lazy.force pool))
      (fun () -> f (Pool { pool; workers; utility = false }))

(* Utility QoS can be restored. Linux nice cannot, so let an expendable thread
   and its own workers inherit the lower priority, never an Eio or foreground worker. *)
let background par f =
  if priority false then
    utility (fun () ->
        f (match par with Sequential -> Sequential | Pool p -> Pool { p with utility = true }))
  else
    let answer = ref None in
    let job () =
      ignore (priority true);
      answer :=
        Some
          (match run f with v -> Ok v | exception e -> Error (e, Printexc.get_raw_backtrace ()))
    in
    Thread.join (Thread.create job ());
    match Option.get !answer with Ok v -> v | Error (e, bt) -> Printexc.raise_with_backtrace e bt

(* Small work is not worth a hand-off: a chunk is at least this many elements. *)
let min_chunk = 4

(* Starting the domains costs about 0.7 ms: light work does not pay it, and below this many
   elements is not worth handing off at all. *)
let light_min = 64

(* Dev may receive a smaller grant between two maps. Keep the parked
   domains, but enqueue at most one chunk per granted core in that case. *)
let granted = Atomic.make max_int
let limit n = Atomic.set granted n

let map ?(light = false) ?(heavy = false) t f l =
  match t with
  | Sequential -> List.map f l
  (* A map from inside a worker runs where it is: the pool never waits on itself. *)
  | Pool _ when Atomic.get granted <= 1 || not (Domain.is_main_domain ()) -> List.map f l
  | Pool { pool; _ } when light && not (Lazy.is_val pool) -> List.map f l
  | Pool { pool; workers; utility = low } ->
      let a = Array.of_list l in
      let n = Array.length a in
      if n < if light then light_min else if heavy then 2 else 2 * min_chunk then List.map f l
      else
        (* About four chunks per domain balances uneven pages without paying per element; heavy
           elements are a chunk each. *)
        let chunks =
          let normal =
            if heavy then n else min ((workers + 1) * 4) ((n + min_chunk - 1) / min_chunk)
          in
          let grant = Atomic.get granted in
          if grant <= workers then min normal grant else normal
        in
        let size = (n + chunks - 1) / chunks in
        (* Rounding the size up can leave the last chunks empty (50 elements in 12 chunks of 5):
           only as many chunks as the size needs. *)
        let chunks = (n + size - 1) / size in
        (* Each chunk fills its own slot: nothing is shared between chunks. A failure keeps the
           backtrace of the domain it happened on. *)
        let results = Array.make chunks (Ok [||]) in
        let worker = Lfm_base.Stage.worker () in
        let work c =
          worker @@ fun () ->
          let lo = c * size in
          results.(c) <-
            (match Array.init (min n (lo + size) - lo) (fun k -> f a.(lo + k)) with
            | part -> Ok part
            | exception e -> Error (e, Printexc.get_raw_backtrace ()))
        in
        let p = Lazy.force pool in
        grow p (min workers (Atomic.get granted - 1));
        let left = ref (chunks - 1) and m = Mutex.create () and all_done = Condition.create () in
        Mutex.protect p.lock (fun () ->
            for c = 1 to chunks - 1 do
              Queue.add
                (fun () ->
                  if low then utility (fun () -> work c) else work c;
                  Mutex.protect m (fun () ->
                      decr left;
                      if !left = 0 then Condition.signal all_done))
                p.jobs
            done;
            Condition.broadcast p.ready);
        work 0;
        (* The main domain helps with what is still queued, then waits for the rest. Maps are
           called from the main domain, one inside another only through [both]; any queued job is
           safe to run here, and this map waits only for its own chunks. *)
        let rec help () =
          match take p with
          | Some j ->
              j ();
              help ()
          | None -> ()
        in
        help ();
        Mutex.protect m (fun () ->
            while !left > 0 do
              Condition.wait all_done m
            done);
        (* Every chunk finishes before the first failure is raised: none outlives the map. *)
        Array.to_list results
        |> List.concat_map (function
          | Ok part -> Array.to_list part
          | Error (e, bt) -> Printexc.raise_with_backtrace e bt)

let iter ?light ?heavy t f l = ignore (map ?light ?heavy t f l)

(* Two independent pieces of work at once: [f] here, so the maps it calls stay parallel, and [g] on
   a worker domain when the pool has one free. *)
let both t f g =
  let a = ref None and b = ref None in
  iter ~heavy:true t (fun k -> k ()) [ (fun () -> a := Some (f ())); (fun () -> b := Some (g ())) ];
  match (!a, !b) with Some a, Some b -> (a, b) | _ -> assert false

let%test "map keeps order and matches List.map, sequential or pooled [budget 300ms: pool start]" =
  let l = List.init 1000 (fun i -> i) in
  let f i = i * i mod 97 in
  map sequential f l = List.map f l
  && run ~domains:4 (fun p -> map p f l = List.map f l && map p f [] = [])

let%test "every length splits into whole chunks [budget 300ms: pool start]" =
  run ~domains:3 (fun p ->
      List.for_all
        (fun n ->
          let l = List.init n Fun.id in
          map p succ l = List.map succ l)
        (List.init 120 Fun.id))

let%test "an exception in one element is raised [budget 300ms: pool start]" =
  run ~domains:4 (fun p ->
      match map p (fun i -> if i = 500 then failwith "boom" else i) (List.init 1000 Fun.id) with
      | _ -> false
      | exception Failure m -> m = "boom")

let%test
    "a light map never starts the domains, and uses them once running [budget 300ms: pool start]" =
  run ~domains:4 (fun p ->
      let started () = match p with Pool { pool; _ } -> Lazy.is_val pool | Sequential -> false in
      let l = List.init 200 Fun.id in
      map ~light:true p succ l = List.map succ l
      && (not (started ()))
      && map p succ l = List.map succ l
      && started ()
      && map ~light:true p succ l = List.map succ l)

let%test
    "a heavy map runs even two elements on two domains; an ordinary one keeps them on one [budget \
     300ms: pool start]" =
  run ~domains:2 (fun p ->
      let where ?heavy () =
        (* Each element busy long enough that the other domain takes the second one. *)
        List.sort_uniq compare
          (map ?heavy p
             (fun _ ->
               Unix.sleepf 0.02;
               (Domain.self () :> int))
             [ 1; 2 ])
      in
      List.length (where ~heavy:true ()) = 2 && List.length (where ()) = 1)

let%test
    "both: the two run at the same time, the first on the calling domain [budget 300ms: pool start]"
    =
  (* Each side waits for the other to have started: only work running at once gets past it. *)
  let meet mine theirs =
    Atomic.set mine true;
    let t = Unix.gettimeofday () in
    while (not (Atomic.get theirs)) && Unix.gettimeofday () -. t < 5. do
      Unix.sleepf 0.0005
    done;
    Atomic.get theirs
  in
  both sequential (fun () -> 1) (fun () -> 2) = (1, 2)
  && run ~domains:2 (fun p ->
      let here = (Domain.self () :> int) and a = Atomic.make false and b = Atomic.make false in
      let (main, met_g), met_f =
        both p (fun () -> ((Domain.self () :> int), meet a b)) (fun () -> meet b a)
      in
      main = here && met_g && met_f)

let%test "both: an exception in either is raised once both are done [budget 300ms: pool start]" =
  run ~domains:2 (fun p ->
      let finished = Atomic.make false in
      match
        both p
          (fun () -> failwith "first")
          (fun () ->
            Unix.sleepf 0.01;
            Atomic.set finished true)
      with
      | _ -> false
      | exception Failure m -> m = "first" && Atomic.get finished)

let%test "a pool that rested works again, as before [budget 300ms: pool start]" =
  run ~domains:4 (fun p ->
      let l = List.init 1000 Fun.id in
      let running () =
        match p with Pool { pool; _ } -> List.length (Lazy.force pool).domains | Sequential -> 0
      in
      let round () = map p succ l = List.map succ l && running () = 3 in
      rest sequential;
      rest p;
      round ()
      && (rest p;
          running () = 0)
      && round ()
      &&
      (rest p;
       rest p;
       round ()))

let%test "maps that come while the pool goes to rest finish [budget 300ms: pool start]" =
  run ~domains:3 (fun p ->
      let l = List.init 64 Fun.id in
      let ended = Atomic.make false in
      let sleeper =
        Thread.create
          (fun () ->
            while not (Atomic.get ended) do
              rest p;
              Thread.yield ()
            done)
          ()
      in
      let right = List.for_all (fun _ -> map p succ l = List.map succ l) (List.init 40 Fun.id) in
      Atomic.set ended true;
      Thread.join sleeper;
      right)
