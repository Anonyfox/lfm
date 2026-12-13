let once f =
  let lock = Mutex.create () and value = Atomic.make None in
  fun () ->
    match Atomic.get value with
    | Some v -> v
    | None ->
        Mutex.protect lock (fun () ->
            match Atomic.get value with
            | Some v -> v
            | None ->
                let v = f () in
                Atomic.set value (Some v);
                v)

let%test "computed once, whichever domains ask first" =
  let calls = Atomic.make 0 in
  let v =
    once (fun () ->
        Atomic.incr calls;
        Unix.sleepf 0.002;
        42)
  in
  let ds = List.init 4 (fun _ -> Domain.spawn v) in
  let here = v () in
  List.for_all (fun d -> Domain.join d = here) ds && Atomic.get calls = 1
