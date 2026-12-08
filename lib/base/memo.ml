(* Two generations: [last] holds what the previous run kept, [now] what this run used. A value found in
   [last] moves to [now]; advancing makes [now] the new [last]. One lock: lookups are a hash and a
   move, far cheaper than the work they save. *)
type 'a t = {
  lock : Mutex.t;
  mutable last : (string, 'a) Hashtbl.t;
  mutable now : (string, 'a) Hashtbl.t;
}

let create () = { lock = Mutex.create (); last = Hashtbl.create 64; now = Hashtbl.create 64 }

let find t key ~valid =
  let v =
    Mutex.protect t.lock (fun () ->
        match Hashtbl.find_opt t.now key with
        | Some v -> Some v
        | None -> (
            match Hashtbl.find_opt t.last key with
            | Some v ->
                Hashtbl.remove t.last key;
                Some v
            | None -> None))
  in
  (* Validation reads files: outside the lock. A valid value joins this run. *)
  match v with
  | Some v when valid v ->
      Mutex.protect t.lock (fun () -> Hashtbl.replace t.now key v);
      Some v
  | _ -> None

let add t key v = Mutex.protect t.lock (fun () -> Hashtbl.replace t.now key v)

let advance t =
  Mutex.protect t.lock (fun () ->
      t.last <- t.now;
      t.now <- Hashtbl.create (max 64 (Hashtbl.length t.last)))

let length t = Mutex.protect t.lock (fun () -> Hashtbl.length t.last + Hashtbl.length t.now)

let%test "a run keeps what it used; a value no longer valid is dropped" =
  let t = create () in
  add t "a" 1;
  add t "b" 2;
  advance t;
  let a = find t "a" ~valid:(fun _ -> true) and b = find t "b" ~valid:(fun _ -> false) in
  advance t;
  a = Some 1 && b = None
  && find t "a" ~valid:(fun _ -> true) = Some 1
  && find t "b" ~valid:(fun _ -> true) = None
  &&
  (advance t;
   advance t;
   length t = 0)

let%test "found twice in one run, kept once" =
  let t = create () in
  add t "k" "v";
  advance t;
  find t "k" ~valid:(fun _ -> true) = Some "v"
  && find t "k" ~valid:(fun _ -> true) = Some "v"
  && length t = 1
