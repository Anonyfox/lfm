(* A per-language cache that domains read without a lock: the parsed values sit in an immutable
   list behind an atomic; only a miss takes the lock, parses, and publishes a longer list. *)
let table (load : string -> 'a option) : string -> 'a option =
  let cache = Atomic.make [] and lock = Mutex.create () in
  fun lang ->
    match List.assoc_opt lang (Atomic.get cache) with
    | Some v -> v
    | None -> (
        Mutex.protect lock @@ fun () ->
        match List.assoc_opt lang (Atomic.get cache) with
        | Some v -> v
        | None ->
            let v = load lang in
            Atomic.set cache ((lang, v) :: Atomic.get cache);
            v)
