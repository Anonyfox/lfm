(* Process lifetime and local clients. One Eio domain owns the log, deadlines and
   subscriptions. A client blocking on its socket never holds up a compile. *)
open Lfm_base
module R = Lfm_agent.Rpc

type origin = Terminal | Hook

type t = {
  root : string;
  url : string;
  origin : origin;
  mode : R.watch_mode;
  started : float;
  mutable last : float;
  mutable terminal : bool;
  mutable hooked : bool;
  mutable browsers : int;
  mutable waiting : int;
  sessions : (string, unit) Hashtbl.t;
  mutable clients : R.response Eio.Stream.t list;
  mutable latest : R.response;
  changed : Eio.Condition.t;
  mutable generation : int;
  done_ : int Eio.Promise.t;
  finish : int Eio.Promise.u;
}

let create ~root ~url ~mode origin =
  let done_, finish = Eio.Promise.create () in
  let started = Unix.gettimeofday () in
  {
    root;
    url;
    origin;
    mode;
    started;
    last = started;
    terminal = origin = Terminal;
    hooked = false;
    browsers = 0;
    waiting = 0;
    sessions = Hashtbl.create 4;
    clients = [];
    latest = Log ("lfm dev  " ^ url ^ "  ·  " ^ R.mode_name mode ^ "  ·  compiling…", []);
    changed = Eio.Condition.create ();
    generation = 0;
    done_;
    finish;
  }

let mode t = t.mode
let notify t = Eio.Condition.broadcast t.changed
let stop t code = if not (Eio.Promise.is_resolved t.done_) then Eio.Promise.resolve t.finish code

let browsers t n =
  t.browsers <- n;
  notify t

let foreground t = t.waiting > 0 || t.browsers > 0 || t.terminal || t.clients <> []

let log t ~line ~pins =
  let msg = R.Log (line, pins) in
  t.latest <- msg;
  List.iter
    (fun s ->
      if Eio.Stream.length s >= 32 then ignore (Eio.Stream.take_nonblocking s);
      Eio.Stream.add s msg)
    t.clients;
  t.generation <- t.generation + 1;
  notify t

let idle_until t =
  if foreground t then infinity else t.last +. if Hashtbl.length t.sessions = 0 then 900. else 7200.

let rec idle t clock =
  let deadline = idle_until t in
  if deadline <= Unix.gettimeofday () then stop t 0
  else
    let changed () = Eio.Condition.await_no_mutex t.changed in
    if Float.is_infinite deadline then changed ()
    else Eio.Fiber.first changed (fun () -> Eio.Time.sleep_until clock deadline);
    idle t clock

let send flow response = Eio.Flow.copy_string (R.encode response) flow

let attach t flow eof =
  let stream = Eio.Stream.create 32 in
  t.clients <- stream :: t.clients;
  notify t;
  Fun.protect ~finally:(fun () ->
      t.clients <- List.filter (( != ) stream) t.clients;
      notify t)
  @@ fun () ->
  let rec follow () =
    send flow (Eio.Stream.take stream);
    follow ()
  in
  Eio.Fiber.first eof (fun () ->
      if t.generation > 1 then
        send flow (Log ("lfm dev  " ^ t.url ^ "  ·  " ^ R.mode_name t.mode, []));
      send flow t.latest;
      follow ())

let request t ~clock ~check ~exclusive flow =
  let reader = Eio.Buf_read.of_flow ~max_size:65536 flow in
  let eof () = try ignore (Eio.Buf_read.any_char reader) with End_of_file -> () in
  let msg = Eio.Time.with_timeout_exn clock 3. (fun () -> Eio.Buf_read.line reader) in
  match R.parse msg with
  | None -> send flow (Failed "invalid request")
  | Some r -> (
      match r.action with
      | Status ->
          send flow
            (Running
               {
                 mode = t.mode;
                 site = t.root;
                 url = t.url;
                 started = t.started;
                 last = t.last;
                 resident = R.resident ();
               })
      | Stop ->
          send flow Stopped;
          stop t 0
      | Attach -> attach t flow eof
      | End ->
          ignore (check r);
          Option.iter (Hashtbl.remove t.sessions) r.lease;
          notify t;
          send flow Stopped
      | Check query ->
          t.last <- Unix.gettimeofday ();
          if List.mem query [ Pre; Hook; Gate ] then t.hooked <- true;
          Option.iter (fun key -> Hashtbl.replace t.sessions key ()) r.lease;
          t.waiting <- t.waiting + 1;
          notify t;
          Fun.protect ~finally:(fun () ->
              t.waiting <- t.waiting - 1;
              notify t)
          @@ fun () ->
          if r.build <> Stage.build_id && query <> Compile then
            exclusive (fun () ->
                try
                  match t.origin with
                  | Hook ->
                      send flow Replace;
                      stop t 0
                  | Terminal ->
                      send flow Local;
                      Eio.Time.with_timeout_exn clock 55. eof
                with Eio.Io _ | Eio.Time.Timeout -> ())
          else
            let generation = t.generation in
            let respond () =
              let data = check r in
              if query = Wait && generation <> 0 && generation = t.generation then (
                Eio.Condition.loop_no_mutex t.changed (fun () ->
                    if generation = t.generation then None else Some ());
                send flow (Answer (t.url, check r)))
              else send flow (Answer (t.url, data))
            in
            Eio.Fiber.first eof respond)

let serve t ~sw ~clock ~slots ~socket ~check ~exclusive =
  Eio.Fiber.fork_daemon ~sw (fun () ->
      Sockets.with_fd slots socket @@ fun socket ->
      Eio.Switch.run @@ fun sw ->
      let listener = Eio_unix.Net.import_socket_listening ~sw ~close_unix:false socket in
      Sockets.serve slots listener (fun flow ->
          let fd = Eio_unix.Net.fd flow in
          if Eio_unix.Fd.use_exn "peer" fd R.same_user then
            try request t ~clock ~check ~exclusive flow
            with Eio.Io _ | Eio.Time.Timeout | End_of_file | Failure _ -> ()));
  Eio.Fiber.fork_daemon ~sw (fun () ->
      idle t clock;
      `Stop_daemon)

(* Wake the event loop on a signal even when the only deadline is midnight. *)
let signals t ~sw =
  let rd, wr = Unix.pipe ~cloexec:true () in
  Unix.set_nonblock wr;
  let handle s c =
    Sys.signal s
      (Sys.Signal_handle
         (fun _ -> try ignore (Unix.single_write_substring wr c 0 1) with Unix.Unix_error _ -> ()))
  in
  let signals =
    List.map
      (fun (n, c) -> (n, handle n c))
      [ (Sys.sigterm, "t"); (Sys.sigint, "i"); (Sys.sighup, "h") ]
  in
  Eio.Switch.on_release sw (fun () ->
      List.iter (fun (n, h) -> Sys.set_signal n h) signals;
      Unix.close rd;
      Unix.close wr);
  Eio.Fiber.fork_daemon ~sw (fun () ->
      let rec loop () =
        Eio_unix.await_readable rd;
        let b = Bytes.create 1 in
        ignore (Unix.read rd b 0 1);
        match Bytes.get b 0 with
        | 'h' when t.hooked || t.origin = Hook || t.clients <> [] ->
            t.terminal <- false;
            let fd = Unix.openfile "/dev/null" [ O_RDWR ] 0 in
            List.iter (Unix.dup2 fd) [ Unix.stdin; Unix.stdout; Unix.stderr ];
            Unix.close fd;
            notify t;
            loop ()
        | c ->
            stop t (if c = 'i' then 130 else 143);
            `Stop_daemon
      in
      loop ())

let await t = Eio.Promise.await t.done_

let%test "idle exit follows requests, sessions, browsers and terminals" =
  let t = create ~mode:Events ~root:"." ~url:"" Hook in
  t.last <- 10.;
  let ordinary = idle_until t = 910. in
  Hashtbl.add t.sessions "s" ();
  let session = idle_until t = 7210. in
  browsers t 1;
  let browser = idle_until t = infinity in
  browsers t 0;
  Hashtbl.remove t.sessions "s";
  ordinary && session && browser
  && idle_until t = 910.
  && idle_until (create ~mode:Events ~root:"." ~url:"" Terminal) = infinity

let%test "another build replaces a hook, borrows a terminal through EOF, and can always compile" =
  Eio_main.run @@ fun env ->
  let clock = Eio.Stdenv.clock env in
  let run origin build action expected =
    Eio.Switch.run @@ fun sw ->
    let t = create ~mode:Events ~root:"." ~url:"preview" origin in
    let server, client = Eio_unix.Net.socketpair_stream ~sw () in
    let calls = ref 0 and held = ref false and borrowed = ref false in
    let exclusive f =
      held := true;
      Fun.protect ~finally:(fun () -> held := false) f
    in
    let check _ =
      incr calls;
      R.Feedback "ok"
    in
    let request_line =
      Printf.sprintf {|["%s","%s","lease","id","",[],false,false]|} build action ^ "\n"
    in
    let response = R.encode expected in
    let received = ref "" in
    Eio.Time.with_timeout_exn clock 1. (fun () ->
        Eio.Fiber.both
          (fun () -> request t ~clock ~check ~exclusive server)
          (fun () ->
            Eio.Flow.copy_string request_line client;
            let reader = Eio.Buf_read.of_flow ~max_size:65536 client in
            received := Eio.Buf_read.take (String.length response) reader;
            borrowed := !held;
            Eio.Flow.shutdown client `Send));
    !received = response && (not !held) && t.waiting = 0
    && !borrowed = (expected = R.Local)
    && Eio.Promise.is_resolved t.done_ = (expected = R.Replace)
    && !calls = match expected with Answer _ -> 1 | _ -> 0
  in
  let normal = R.Answer ("preview", Feedback "ok") in
  run Hook "different" "hook" Replace
  && run Terminal "different" "gate" Local
  && run Hook "different" "compile" normal
  && run Terminal "different" "compile" normal
  && run Hook Stage.build_id "hook" normal
  && run Terminal Stage.build_id "gate" normal
