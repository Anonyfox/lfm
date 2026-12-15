(* Mark a hit in place. On an ordinary edit every entry is used again, so advancing
   needs neither a table walk nor a copy. Removed pages disappear at the end of the run. *)
type 'a entry = { value : 'a; mutable seen : int }

type 'a generation = {
  entries : (string, 'a entry) Hashtbl.t;
  mutable number : int;
  mutable used : int;
}

type 'a t = { lock : Mutex.t; scopes : (string, 'a generation) Hashtbl.t }

let create () = { lock = Mutex.create (); scopes = Hashtbl.create 4 }

(* Under the lock. *)
let generation t scope =
  match Hashtbl.find_opt t.scopes scope with
  | Some g -> g
  | None ->
      let g = { entries = Hashtbl.create 64; number = 0; used = 0 } in
      Hashtbl.add t.scopes scope g;
      g

let touch g e =
  if e.seen <> g.number then (
    g.used <- g.used + 1;
    e.seen <- g.number)

let find t ~scope key ~valid =
  let entry =
    Mutex.protect t.lock (fun () ->
        let g = generation t scope in
        let e = Hashtbl.find_opt g.entries key in
        Option.iter (touch g) e;
        e)
  in
  (* Validation may read files. If it fails, discard only the entry we checked:
     another domain may have replaced it in the meantime. *)
  match entry with
  | None -> None
  | Some e when valid e.value -> Some e.value
  | Some e ->
      Mutex.protect t.lock (fun () ->
          let g = generation t scope in
          match Hashtbl.find_opt g.entries key with
          | Some current when current == e ->
              if e.seen = g.number then g.used <- g.used - 1;
              Hashtbl.remove g.entries key
          | _ -> ());
      None

let add t ~scope key value =
  Mutex.protect t.lock (fun () ->
      let g = generation t scope in
      (match Hashtbl.find_opt g.entries key with
      | Some e when e.seen = g.number -> ()
      | _ -> g.used <- g.used + 1);
      Hashtbl.replace g.entries key { value; seen = g.number })

let advance t ~scope =
  Mutex.protect t.lock (fun () ->
      let g = generation t scope in
      if g.used = 0 then Hashtbl.clear g.entries
      else if g.used <> Hashtbl.length g.entries then
        Hashtbl.filter_map_inplace (fun _ e -> if e.seen = g.number then Some e else None) g.entries;
      g.used <- 0;
      g.number <- g.number + 1)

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

let%test "two hits and a replacement count once when a sibling drops out" =
  let t = create () and scope = "test" in
  let get k = find t ~scope k ~valid:(fun _ -> true) in
  add t ~scope "live" 1;
  add t ~scope "gone" 2;
  advance t ~scope;
  ignore (get "live");
  ignore (get "live");
  add t ~scope "live" 3;
  advance t ~scope;
  get "gone" = None && get "live" = Some 3
