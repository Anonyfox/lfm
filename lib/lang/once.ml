(* A per-language cache that domains read without a lock: the parsed values sit in an immutable
   list behind an atomic; only a miss takes the lock, parses, and publishes a longer list. *)
let rec find lang = function
  | [] -> None
  | (l, v) :: rest -> if String.equal l lang then Some v else find lang rest

let table (load : string -> 'a option) : string -> 'a option =
  let cache = Atomic.make [] and lock = Mutex.create () in
  fun lang ->
    (* Called for every word by the readers: a string comparison, not a polymorphic one. *)
    match find lang (Atomic.get cache) with
    | Some v -> v
    | None -> (
        Mutex.protect lock @@ fun () ->
        match find lang (Atomic.get cache) with
        | Some v -> v
        | None ->
            let v = load lang in
            Atomic.set cache ((lang, v) :: Atomic.get cache);
            v)
