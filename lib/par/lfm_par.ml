type io = {
  net : [ `Generic ] Eio.Net.ty Eio.Resource.t;
  clock : float Eio.Time.clock_ty Eio.Resource.t;
}

type t =
  | Sequential of io option
  | Pool of { pool : Eio.Executor_pool.t Lazy.t; sw : Eio.Switch.t; workers : int; io : io }

let sequential = Sequential None
let io = function Sequential io -> io | Pool { io; _ } -> Some io

let run ?domains f =
  Eio_main.run @@ fun env ->
  Eio.Switch.run @@ fun sw ->
  let io =
    {
      net = (Eio.Stdenv.net env :> [ `Generic ] Eio.Net.ty Eio.Resource.t);
      clock = Eio.Stdenv.clock env;
    }
  in
  (* The main domain works too: it takes the first chunk of every map. *)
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
  (* Rendering allocates many short-lived nodes, and every minor collection pauses all domains: a
     1M-word minor heap (8 MB per domain) measured about 10 % faster on 1,000 pages, larger worse. *)
  Gc.set { (Gc.get ()) with minor_heap_size = 1 lsl 20 };
  if workers = 0 then f (Sequential (Some io))
  else
    (* Domains start on the first map that needs them: a run that never does pays nothing. Maps
       are only called from the main domain, so forcing the lazy value is never contended. *)
    let pool =
      lazy (Eio.Executor_pool.create ~sw (Eio.Stdenv.domain_mgr env) ~domain_count:workers)
    in
    f (Pool { pool; sw; workers; io })

(* Small work is not worth a hand-off: a chunk is at least this many elements. *)
let min_chunk = 4

let map t f l =
  match t with
  | Sequential _ -> List.map f l
  (* A map from inside a worker runs where it is: the pool never waits on itself. *)
  | Pool _ when not (Domain.is_main_domain ()) -> List.map f l
  | Pool { pool; sw; workers; _ } ->
      let a = Array.of_list l in
      let n = Array.length a in
      if n < 2 * min_chunk then List.map f l
      else
        (* About four chunks per domain balances uneven pages without paying per element. *)
        let chunks = min ((workers + 1) * 4) ((n + min_chunk - 1) / min_chunk) in
        let size = (n + chunks - 1) / chunks in
        (* Rounding the size up can leave the last chunks empty (50 elements in 12 chunks of 5):
           only as many chunks as the size needs. *)
        let chunks = (n + size - 1) / size in
        (* Each chunk returns its own results, in order: nothing is shared, nothing is unfilled. *)
        (* A failure keeps the backtrace of the domain it happened on. *)
        let work c () =
          let lo = c * size in
          match Array.init (min n (lo + size) - lo) (fun k -> f a.(lo + k)) with
          | part -> Ok part
          | exception e -> Error (e, Printexc.get_raw_backtrace ())
        in
        let pool = Lazy.force pool in
        let promises =
          List.init (chunks - 1) (fun c ->
              Eio.Executor_pool.submit_fork ~sw pool ~weight:1.0 (work (c + 1)))
        in
        let first = work 0 () in
        (* Every chunk finishes before the first failure is raised: none outlives the map. *)
        let results =
          first
          :: List.map
               (fun p ->
                 match Eio.Promise.await p with
                 | Ok r -> r
                 | Error e -> Error (e, Printexc.get_callstack 0))
               promises
        in
        List.concat_map
          (function
            | Ok part -> Array.to_list part | Error (e, bt) -> Printexc.raise_with_backtrace e bt)
          results

let iter t f l = ignore (map t f l)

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
