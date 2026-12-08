(* Per scope, two generations: [last] holds what the previous run kept, [now] what this run used. A
   value found in [last] moves to [now]; advancing makes [now] the new [last]. One lock: lookups are
   a hash and a move, far cheaper than the work they save. *)
type 'a generations = {
  mutable last : (string, 'a) Hashtbl.t;
  mutable now : (string, 'a) Hashtbl.t;
}

type 'a t = { lock : Mutex.t; scopes : (string, 'a generations) Hashtbl.t }

let create () = { lock = Mutex.create (); scopes = Hashtbl.create 4 }

(* Under the lock. *)
let generations t scope =
  match Hashtbl.find_opt t.scopes scope with
  | Some g -> g
  | None ->
      let g = { last = Hashtbl.create 64; now = Hashtbl.create 64 } in
      Hashtbl.replace t.scopes scope g;
      g

let find t ~scope key ~valid =
  let v =
    Mutex.protect t.lock (fun () ->
        let g = generations t scope in
        match Hashtbl.find_opt g.now key with
        | Some v -> Some v
        | None -> (
            match Hashtbl.find_opt g.last key with
            | Some v ->
                Hashtbl.remove g.last key;
                Some v
            | None -> None))
  in
  (* Validation reads files: outside the lock. A valid value joins this run. *)
  match v with
  | Some v when valid v ->
      Mutex.protect t.lock (fun () -> Hashtbl.replace (generations t scope).now key v);
      Some v
  | _ -> None

let add t ~scope key v =
  Mutex.protect t.lock (fun () -> Hashtbl.replace (generations t scope).now key v)

let advance t ~scope =
  Mutex.protect t.lock (fun () ->
      let g = generations t scope in
      g.last <- g.now;
      g.now <- Hashtbl.create (max 64 (Hashtbl.length g.last)))

let%test "a run keeps what it used; a value no longer valid is dropped" =
  let t = create () and scope = "s" in
  add t ~scope "a" 1;
  add t ~scope "b" 2;
  advance t ~scope;
  let a = find t ~scope "a" ~valid:(fun _ -> true)
  and b = find t ~scope "b" ~valid:(fun _ -> false) in
  advance t ~scope;
  a = Some 1 && b = None
  && find t ~scope "a" ~valid:(fun _ -> true) = Some 1
  && find t ~scope "b" ~valid:(fun _ -> true) = None
  &&
  (advance t ~scope;
   advance t ~scope;
   find t ~scope "a" ~valid:(fun _ -> true) = None)

let%test "another scope's runs drop nothing of this one" =
  let t = create () in
  add t ~scope:"a" "k" "v";
  advance t ~scope:"a";
  add t ~scope:"b" "k" "w";
  advance t ~scope:"b";
  advance t ~scope:"b";
  find t ~scope:"a" "k" ~valid:(fun _ -> true) = Some "v"
