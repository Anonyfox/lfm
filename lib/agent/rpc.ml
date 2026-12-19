(* One local connection per call. A bounded JSON request line, then a length-prefixed
   JSON answer (a stream of answers for an attached terminal). *)
open Lfm_base
module Lock = Lfm_compile.Lock

type query = Pre | Hook | Gate | Compile | Wait
type action = Check of query | Status | Stop | Attach | End

type request = {
  build : string;
  action : action;
  lease : string option;
  session : string option;
  call : string;
  files : string list;
  printed : bool;
  starter : bool;
  manifest : bool;
}

type watch_mode = Events | Rescan | Unknown

type status = {
  mode : watch_mode;
  site : string;
  url : string;
  started : float;
  last : float;
  resident : int;
}

type answer = Report of Verdict.t * Json.t | Feedback of string

type response =
  | Answer of string * answer
  | Running of status
  | Log of string * string list
  | Stopped
  | Replace
  | Local
  | Failed of string

let request ?lease ?session ?(call = "") ?(files = []) ?(printed = false) ?(manifest = false) action
    =
  {
    build = Stage.build_id;
    action;
    lease;
    session;
    call;
    files;
    printed;
    starter = false;
    manifest;
  }

let string s = `String s
let opt = function Some s -> string s | None -> `Null
let optional = function `String s -> Some s | _ -> None

let actions =
  [
    ("pre", Check Pre);
    ("gate", Check Gate);
    ("hook", Check Hook);
    ("compile", Check Compile);
    ("wait", Check Wait);
    ("status", Status);
    ("stop", Stop);
    ("attach", Attach);
    ("end", End);
  ]

(* A field added later is sent only when set: a running dev of another build still reads the line,
   and can always compile. *)
let line r =
  let name = fst (List.find (fun (_, a) -> a = r.action) actions) in
  Json.to_string
    (`List
       ([
          string r.build;
          string name;
          opt r.lease;
          opt r.session;
          string r.call;
          `List (List.map string r.files);
          `Bool r.printed;
          `Bool r.starter;
        ]
       @ if r.manifest then [ `Bool true ] else []))
  ^ "\n"

let parse s =
  match Json.of_string s with
  | Ok
      (`List
         (`String build
         :: `String op
         :: lease :: session
         :: `String call
         :: `List files
         :: `Bool printed
         :: `Bool starter
         :: (([] | [ `Bool _ ]) as later))) ->
      let manifest = later = [ `Bool true ] in
      Option.map
        (fun action ->
          {
            build;
            action;
            lease = optional lease;
            session = optional session;
            call;
            files = List.filter_map optional files;
            printed;
            starter;
            manifest;
          })
        (List.assoc_opt op actions)
  | _ -> None

let mode_name = function Events -> "events + cookies" | Rescan -> "rescan" | Unknown -> "unknown"

let info s : Json.t =
  `Assoc
    [
      ("site", string s.site);
      ("url", string s.url);
      ("start", `Float s.started);
      ("lastRequest", `Float s.last);
      ("residentBytes", `Int s.resident);
      ("watchMode", string (mode_name s.mode));
    ]

let encode reply =
  let body =
    Json.to_string
      (match reply with
      | Answer (url, Report (v, details)) ->
          `List [ string "answer"; string url; Verdict.to_json v; details ]
      | Answer (url, Feedback text) -> `List [ string "answer"; string url; `Null; string text ]
      | Running s -> info s
      | Log (s, pins) -> `List [ string "log"; string s; `List (List.map string pins) ]
      | Stopped -> string "stopped"
      | Replace -> string "replace"
      | Local -> string "local"
      | Failed why -> `List [ string "error"; string why ])
  in
  let header = Bytes.create 4 in
  Bytes.set_int32_be header 0 (Int32.of_int (String.length body));
  Bytes.to_string header ^ body

let decode s =
  let num = function `Float x -> x | `Int n -> float n | _ -> raise End_of_file in
  match Json.of_string s with
  | Ok (`List [ `String "answer"; `String url; `Null; `String text ]) -> Answer (url, Feedback text)
  | Ok (`List [ `String "answer"; `String url; v; details ]) -> (
      match Verdict.of_json v with
      | Some verdict -> Answer (url, Report (verdict, details))
      | None -> raise End_of_file)
  | Ok (`List [ `String "log"; `String l; `List pins ]) -> Log (l, List.filter_map optional pins)
  | Ok
      (`Assoc
         (("site", `String site)
         :: ("url", `String url)
         :: ("start", a)
         :: ("lastRequest", b)
         :: ("residentBytes", `Int resident)
         :: rest)) ->
      let mode =
        match List.assoc_opt "watchMode" rest with
        | Some (`String name) when name = mode_name Events -> Events
        | Some (`String name) when name = mode_name Rescan -> Rescan
        | _ -> Unknown
      in
      Running { mode; site; url; started = num a; last = num b; resident }
  | Ok (`String "stopped") -> Stopped
  | Ok (`String "replace") -> Replace
  | Ok (`String "local") -> Local
  | Ok (`List [ `String "error"; `String why ]) -> Failed why
  | _ -> raise End_of_file

external same_user : Unix.file_descr -> bool = "lfm_same_user"
external resident : unit -> int = "lfm_resident"

external detach : string -> string -> string array -> Unix.file_descr -> Unix.file_descr -> unit
  = "lfm_detach"

let environment entries =
  let keep s =
    let k = String.sub s 0 (String.index s '=') in
    List.mem k [ "PATH"; "HOME"; "TMPDIR"; "LANG"; "LANGUAGE" ]
    || String.starts_with ~prefix:"LC_" k
    || String.starts_with ~prefix:"LFM_" k
  in
  Array.of_list (List.filter keep (Array.to_list entries))

let name = "dev.sock"
let address = Unix.ADDR_UNIX name
let socket () = Unix.socket ~cloexec:true Unix.PF_UNIX Unix.SOCK_STREAM 0

(* Only command startup and the single-threaded client enter here. No server fiber
   changes folders. A full checkout path need never fit in sockaddr_un. *)
let relative root f =
  let cwd = Sys.getcwd () in
  Unix.chdir (Filename.concat root ".lfm");
  Fun.protect ~finally:(fun () -> Unix.chdir cwd) f

let clear root =
  relative root @@ fun () ->
  (* Only the lock holder may replace a crash remnant. Never unlink a user's file. *)
  match Unix.lstat name with
  | { st_kind = S_SOCK; _ } -> Unix.unlink name
  | _ -> raise (Sys_error ".lfm/dev.sock is not a socket")
  | exception Unix.Unix_error (ENOENT, _, _) -> ()

let bind root =
  relative root @@ fun () ->
  let fd = socket () in
  try
    Unix.bind fd address;
    Unix.chmod name 0o600;
    Unix.listen fd 64;
    fd
  with e ->
    Unix.close fd;
    raise e

let connect_if trusted root =
  let fd = socket () in
  try
    Unix.set_nonblock fd;
    relative root (fun () -> Unix.connect fd address);
    if not (trusted fd) then raise End_of_file;
    Some fd
  with Unix.Unix_error _ | End_of_file ->
    Unix.close fd;
    None

let connect = connect_if same_user

exception Timeout

let now = Unix.gettimeofday

let transfer fd deadline write buf =
  let rec loop pos =
    if pos < Bytes.length buf then (
      let left = deadline -. now () in
      if left <= 0. then raise Timeout;
      match (if write then Unix.write else Unix.read) fd buf pos (Bytes.length buf - pos) with
      | 0 -> raise End_of_file
      | n -> loop (pos + n)
      | exception Unix.Unix_error ((EAGAIN | EWOULDBLOCK), _, _) ->
          let reads, writes = if write then ([], [ fd ]) else ([ fd ], []) in
          let timeout = if Float.is_infinite left then -1. else left in
          if Unix.select reads writes [] timeout = ([], [], []) then raise Timeout;
          loop pos
      | exception Unix.Unix_error (EINTR, _, _) -> loop pos)
  in
  loop 0

let receive fd deadline =
  let read n =
    let b = Bytes.create n in
    transfer fd deadline false b;
    b
  in
  let n = Int32.to_int (Bytes.get_int32_be (read 4) 0) in
  if n < 0 || n > 128 * 1024 * 1024 then raise End_of_file;
  Prof.count "reply bytes" n;
  decode (Bytes.unsafe_to_string (read n))

let exchange ?(sent = ignore) fd deadline r =
  transfer fd deadline true (Bytes.of_string (line r));
  sent ();
  receive fd deadline

let call ?(timeout = 1.) root r =
  Option.bind (connect root) @@ fun fd ->
  Fun.protect ~finally:(fun () -> Unix.close fd) @@ fun () ->
  try Some (exchange fd (now () +. timeout) r)
  with End_of_file | Unix.Unix_error _ | Timeout -> None

let rec follow fd show =
  match receive fd infinity with
  | Log (l, pins) ->
      show l pins;
      follow fd show
  | _ | (exception End_of_file) -> ()

let attach root ~show =
  match connect root with
  | None -> false
  | Some fd ->
      Fun.protect ~finally:(fun () -> Unix.close fd) @@ fun () ->
      (try
         transfer fd (now () +. 1.) true (Bytes.of_string (line (request Attach)));
         follow fd show
       with Unix.Unix_error _ -> ());
      true

(* A private, one-shot reply from the child. Waiting for the socket alone
   cannot distinguish a slow watch installation from a failed one. *)
let start_with detach root until fd =
  let rd, wr = Unix.pipe ~cloexec:true () in
  Fun.protect ~finally:(fun () -> Unix.close rd) @@ fun () ->
  Fun.protect
    ~finally:(fun () -> Unix.close wr)
    (fun () ->
      detach (Fs.absolute Sys.executable_name) root (environment (Unix.environment ())) fd wr);
  if Unix.select [ rd ] [] [] (max 0. (until -. now ())) = ([], [], []) then
    Error "timed out setting up the site watch and listener"
  else
    let b = Bytes.create 4096 in
    match Unix.read rd b 0 (Bytes.length b) with
    | 0 -> Error "startup channel closed without a reply (child killed or failed to initialise)"
    | 1 when Bytes.get b 0 = '+' -> Ok ()
    | n -> Error (Bytes.sub_string b 0 n)

(* The first successful flock passes through exec. Other callers only wait for the
   listener, never for a PID or for the starter to finish compiling. *)
let ask_using ~connect ~start ~pause ?(sent = ignore) ~deadline ~fallback root r =
  let started = ref false in
  let rec attempt until =
    (* Only a missing listener needs the starter election. A warm hook
       never opens the lock or touches the compiler's state. *)
    match connect root with
    | None when !started -> retry until
    | None -> (
        match Lock.try_start ~root (start root until) with
        | Ok (Ok ()) ->
            started := true;
            attempt until
        | Ok (Error why) -> `Unavailable why
        | Error (Cannot_open why) -> `Unavailable why
        | exception Unix.Unix_error (e, _, _) -> `Unavailable (Unix.error_message e)
        | Error (Busy _) -> retry until)
    | Some fd -> (
        let answer =
          Fun.protect ~finally:(fun () -> Unix.close fd) @@ fun () ->
          match exchange ~sent fd deadline { r with starter = !started } with
          | Local -> `Fallback (fallback ()) (* The terminal keeps its lock until EOF. *)
          | Replace -> `Retry
          | Answer (url, v) -> `Answer (v, if !started then Some url else None)
          | Failed why -> `Unavailable why
          | _ -> `Unavailable "unexpected answer from lfm dev"
          | exception Timeout -> `Timeout
          | exception (End_of_file | Unix.Unix_error _) -> `Unavailable "lfm dev disconnected"
        in
        match answer with
        | `Retry ->
            started := false;
            retry (min deadline (now () +. 10.))
        | (`Answer _ | `Fallback _ | `Unavailable _ | `Timeout) as a -> a)
  and retry until =
    if now () >= until then `Unavailable "lfm dev did not open its socket"
    else (
      pause ();
      attempt until)
  in
  attempt (min deadline (now () +. 10.))

let ask ?sent ~deadline ~fallback root r =
  ask_using ~connect ~start:(start_with detach)
    ~pause:(fun () -> Unix.sleepf 0.005)
    ?sent ~deadline ~fallback root r

let%test "dev status keeps the watch mode across the local socket" =
  let status mode =
    Running { mode; site = "/site"; url = ""; started = 1.; last = 2.; resident = 3 }
  in
  List.for_all
    (fun mode ->
      let wire = encode (status mode) in
      decode (String.sub wire 4 (String.length wire - 4)) = status mode)
    [ Events; Rescan ]
  && decode {|{"site":"/site","url":"","start":1,"lastRequest":2,"residentBytes":3}|}
     = status Unknown

let%test "the local protocol requires a build and preserves the file and session" =
  let r = request ~lease:"a" ~files:[ "a\nb" ] ~session:"s" ~call:"c" (Check Hook) in
  let m = request ~files:[ "/s" ] ~manifest:true (Check Compile) in
  parse (line r) = Some r && parse (line m) = Some m && parse "[]" = None && parse "bad" = None

let%test "a long checkout has a private socket, with the same user on both ends" =
  Lfm_testkit.with_temp_dir "socket" @@ fun d ->
  let root = Filename.concat d (String.make 120 'a') in
  Fs.mkdir_p (Filename.concat root ".lfm");
  let listener = bind root in
  Fun.protect ~finally:(fun () -> Unix.close listener) @@ fun () ->
  let path = Filename.concat root ".lfm/dev.sock" in
  (Unix.stat path).st_perm = 0o600
  &&
  match connect root with
  | None -> false
  | Some client ->
      Fun.protect ~finally:(fun () -> Unix.close client) @@ fun () ->
      let peer, _ = Unix.accept listener in
      Fun.protect ~finally:(fun () -> Unix.close peer) @@ fun () ->
      same_user peer && same_user client

let%test "only locale, lfm settings and the named process paths cross startup" =
  let allowed =
    [
      "PATH=/bin";
      "HOME=/home";
      "TMPDIR=/tmp";
      "LANG=en";
      "LANGUAGE=de";
      "LC_TIME=en";
      "LFM_DOMAINS=1";
    ]
  in
  let private_ =
    [
      "CLAUDECODE=1";
      "CODEX_THREAD_ID=a";
      "PWD=/elsewhere";
      "SANDBOX=x";
      "HOME_EXTRA=value";
      "XDG_STATE_HOME=/state";
      "LFM=other";
      "LANGUAGE_ID=b";
    ]
  in
  environment (Array.of_list (private_ @ allowed)) = Array.of_list allowed

let%test "startup distinguishes readiness, rejection, child death and an expired channel" =
  Lfm_testkit.with_temp_dir "lfm-start" @@ fun root ->
  let reply msg =
    let child _ _ _ _ wr =
      Option.iter (fun s -> ignore (Unix.write_substring wr s 0 (String.length s))) msg
    in
    Lock.try_start ~root (start_with child root (now () +. 1.))
  in
  let retained = ref None in
  let silent _ _ _ _ wr = retained := Some (Unix.dup ~cloexec:true wr) in
  let expired =
    Fun.protect
      ~finally:(fun () -> Option.iter Unix.close !retained)
      (fun () -> Lock.try_start ~root (start_with silent root 0.))
  in
  expired = Ok (Error "timed out setting up the site watch and listener")
  && reply None
     = Ok (Error "startup channel closed without a reply (child killed or failed to initialise)")
  && reply (Some "watch refused") = Ok (Error "watch refused")
  && reply (Some "+") = Ok (Ok ())
  && Lock.try_start ~root ignore = Ok ()

let%test
    "two starters elect one, only it gets the URL, and the last inherited close permits restart" =
  Lfm_testkit.with_temp_dir "lfm-election" @@ fun root ->
  let listener = Atomic.make false and inherited = ref None in
  let run id start pause =
    let peer = ref None in
    let connect _ =
      if not (Atomic.get listener) then None
      else
        let client, server = Unix.socketpair ~cloexec:true Unix.PF_UNIX Unix.SOCK_STREAM 0 in
        peer := Some server;
        let response = encode (Answer ("preview", Feedback id)) in
        transfer server (now () +. 1.) true (Bytes.of_string response);
        Some client
    in
    Fun.protect ~finally:(fun () -> Option.iter Unix.close !peer) @@ fun () ->
    let r = request ~lease:id ~session:id (Check Hook) in
    let answer =
      ask_using ~connect ~start ~pause ~deadline:(now () +. 1.) ~fallback:ignore root r
    in
    let buf = Bytes.create 1024 in
    let n = Unix.read (Option.get !peer) buf 0 1024 in
    (answer, parse (Bytes.sub_string buf 0 n))
  in
  let close () =
    Option.iter Unix.close !inherited;
    inherited := None
  in
  Fun.protect ~finally:close @@ fun () ->
  let other = ref None in
  let start _ _ fd =
    let copy = Unix.dup ~cloexec:true fd in
    inherited := Some copy;
    if not (Lock.inherited ~root copy) then failwith "inherited lock";
    (* The second caller reaches retry only after its own descriptor lost
       the election. Its retry event makes the fake listener available. *)
    other :=
      Some
        (Domain.join
           (Domain.spawn (fun () ->
                run "second"
                  (fun _ _ _ -> failwith "second starter")
                  (fun () -> Atomic.set listener true))));
    Ok ()
  in
  let first = run "first" start (fun () -> failwith "missing listener") in
  let checked id starter url (answer, sent) =
    answer = `Answer (Feedback id, url)
    && sent = Some { (request ~lease:id ~session:id (Check Hook)) with starter }
  in
  let busy = match Lock.try_start ~root ignore with Error (Busy _) -> true | _ -> false in
  close ();
  Atomic.set listener false;
  let restart =
    run "third"
      (fun _ _ _ ->
        Atomic.set listener true;
        Ok ())
      (fun () -> failwith "retry")
  in
  busy
  && checked "first" true (Some "preview") first
  && checked "second" false None (Option.get !other)
  && checked "third" true (Some "preview") restart

let%test "a rejected peer is closed, a stale socket can be replaced, a user file survives" =
  Lfm_testkit.with_temp_dir "lfm-peer" @@ fun root ->
  Fs.mkdir_p (Filename.concat root ".lfm");
  let old = bind root in
  Unix.close old;
  clear root;
  let listener = bind root in
  let rejected =
    Fun.protect ~finally:(fun () -> Unix.close listener) @@ fun () ->
    let refused = connect_if (fun _ -> false) root = None in
    Unix.set_nonblock listener;
    let peer, _ = Unix.accept listener in
    Fun.protect ~finally:(fun () -> Unix.close peer) @@ fun () ->
    Unix.set_nonblock peer;
    refused && Unix.read peer (Bytes.create 1) 0 1 = 0
  in
  clear root;
  let path = Filename.concat root ".lfm/dev.sock" in
  Fs.write_atomic path "mine";
  rejected
  && match clear root with exception Sys_error _ -> Fs.read path = Some "mine" | () -> false

let%test "a starter that fails or never opens its socket gives a bounded failure and frees the lock"
    =
  Lfm_testkit.with_temp_dir "lfm-start" @@ fun root ->
  let attempts = ref 0 in
  let run response =
    ask_using ~deadline:0. ~fallback:ignore
      ~connect:(fun _ -> None)
      ~start:(fun _ _ _ ->
        incr attempts;
        response)
      ~pause:(fun () -> failwith "expired")
      root (request (Check Gate))
  in
  run (Error "startup failed") = `Unavailable "startup failed"
  && run (Ok ()) = `Unavailable "lfm dev did not open its socket"
  && Lock.try_start ~root (fun _ -> run (Ok ()))
     = Ok (`Unavailable "lfm dev did not open its socket")
  && !attempts = 2
  && Lock.try_start ~root ignore = Ok ()
