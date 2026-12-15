open Lfm_base

(* Keep the change itself with a finding. A post-tool name can settle an
   ambiguous write even when the watcher already finished its compile. *)
type change = {
  mutable frames : string list;
  file : string;
  serial : int;
  mutable exact : bool;
  mutable owners : string list;
}

type call = { session : string; id : string; names : string list; start : int }

type t = {
  root : string;
  mutable serial : int;
  mutable calls : call list;
  recent : (string, change) Hashtbl.t;
  answered : (string, int) Hashtbl.t;
  history : change list;
}

let frames c = c.frames
let drawn c pages = c.frames <- pages
let owners c = c.owners
let file c = c.file
let history t = t.history

let create root =
  let prior = Hashtbl.create 32 in
  (try
     List.iter
       (fun (a : State.attribution) ->
         let file = Filename.concat root a.path in
         Hashtbl.replace prior file
           { frames = []; file; serial = 0; exact = true; owners = a.sessions })
       (State.history root)
   with Sys_error _ | Unix.Unix_error _ -> ());
  {
    root;
    serial = 0;
    calls = [];
    recent = Hashtbl.create 32;
    answered = Hashtbl.create 8;
    history = List.of_seq (Hashtbl.to_seq_values prior);
  }

let record t c =
  try
    State.record t.root
      { time = Unix.gettimeofday (); path = Fs.relative ~base:t.root c.file; sessions = c.owners }
  with Unix.Unix_error _ | Sys_error _ -> ()

let begin_call t session id names = t.calls <- { session; id; names; start = t.serial } :: t.calls

let observe t file =
  let matching named =
    List.filter_map
      (fun w ->
        let matches = if named then List.mem file w.names else w.names = [] in
        if matches then Some w.session else None)
      t.calls
    |> List.sort_uniq compare
  in
  let named = matching true in
  t.serial <- t.serial + 1;
  let c =
    {
      file;
      frames = [];
      serial = t.serial;
      exact = named <> [];
      owners = (if named = [] then matching false else named);
    }
  in
  Hashtbl.replace t.recent file c;
  record t c;
  c

let finish t session id names =
  let rec remove acc = function
    | [] -> None
    | w :: rest when w.session = session && w.id = id ->
        t.calls <- List.rev_append acc rest;
        Some w
    | w :: rest -> remove (w :: acc) rest
  in
  let call = remove [] t.calls in
  let since =
    match call with
    | Some c -> c.start
    | None -> Option.value ~default:0 (Hashtbl.find_opt t.answered session)
  in
  let claimed = ref [] in
  let claim exact (c : change) =
    if c.serial > since && not c.exact then (
      c.exact <- exact;
      c.owners <- (if exact then [ session ] else List.sort_uniq compare (session :: c.owners));
      claimed := c :: !claimed;
      record t c)
  in
  (match (call, names) with
  | None, [] -> Hashtbl.iter (fun _ -> claim false) t.recent
  | _, names ->
      List.iter (fun name -> Option.iter (claim true) (Hashtbl.find_opt t.recent name)) names);
  Hashtbl.replace t.answered session t.serial;
  !claimed

let leave t session =
  t.calls <- List.filter (fun w -> w.session <> session) t.calls;
  Hashtbl.remove t.answered session

let%test
    "overlapping shell windows share writes, an edit settles its own, the background writer has no \
     window" =
  Testsite.with_state @@ fun root ->
  let t = create root in
  let save s = observe t (Filename.concat root s) in
  begin_call t "a" "1" [];
  begin_call t "a" "2" [];
  begin_call t "b" "3" [];
  let both = save "shared" in
  begin_call t "c" "4" [ Filename.concat root "only" ];
  let only = save "only" in
  ignore (finish t "a" "1" []);
  ignore (finish t "b" "3" []);
  let a = save "a" in
  ignore (finish t "a" "2" []);
  ignore (finish t "c" "4" []);
  let background = save "background" in
  owners both = [ "a"; "b" ]
  && owners only = [ "c" ]
  && owners a = [ "a" ]
  && owners background = []
  && List.length (history (create root)) = 4

let%test
    "late names outrank shell claims and two shells without starts share only unreported writes" =
  Testsite.with_state @@ fun root ->
  let t = create root in
  let f = Filename.concat root "one" in
  let one = observe t f and two = observe t (Filename.concat root "two") in
  ignore (finish t "a" "1" []);
  ignore (finish t "b" "2" []);
  let shared = owners two = [ "a"; "b" ] in
  ignore (finish t "c" "3" [ f ]);
  shared && owners one = [ "c" ]

let%test "reverse completion closes only the matching call even when two sessions reuse an ID" =
  Testsite.with_state @@ fun root ->
  let t = create root in
  let save name = owners (observe t (Filename.concat root name)) in
  begin_call t "a" "first" [];
  begin_call t "a" "second" [];
  begin_call t "b" "first" [];
  let both = save "both" in
  ignore (finish t "a" "second" []);
  let remaining = save "remaining" in
  ignore (finish t "b" "first" []);
  let last = save "last" in
  ignore (finish t "a" "first" []);
  both = [ "a"; "b" ] && remaining = both && last = [ "a" ] && save "outside" = []
