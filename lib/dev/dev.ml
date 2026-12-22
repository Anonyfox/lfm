(* The loop owns the site's in-memory preview and the terminal log. *)
open Lfm_base
module D = Lfm_site.Discover
module Verdict = Lfm_agent.Verdict
module State = Lfm_agent.State
module Sessions = Lfm_agent.Sessions
module B = Lfm_compile.Build
(* ── The server ── *)

type t = {
  share : Share.t;
  mutable project : D.project;
  output : string;
  port : int;
  mutable products : B.deliverable list;
  mutable verdict : Verdict.t option;
  compiling : bool ref;
  served : Preview.t;
  sessions : Sessions.t;
  frames : Frames_view.t;
  reclaim : unit -> unit;
  mutable links : string list * string list * string list;
  browsers : string list Atomic.t;
  mutable listeners : (string * string Eio.Stream.t) list;
}

let answer t (r : Http.request) =
  let path = Http.path_of r.target in
  let json j =
    Http.respond ~headers:[ ("Content-Type", "application/json") ] 200 (Json.to_string j)
  in
  if not (match r.host with Some h -> Http.local_host ~port:t.port h | None -> false) then
    Http.text 403 "lfm dev answers requests for 127.0.0.1 and localhost only."
  else if r.meth <> "GET" && r.meth <> "HEAD" then Http.text 405 "lfm dev serves GET and HEAD only."
  else if path = "/_dev" then Http.respond ~headers:[ ("Location", "/_dev/") ] 301 ""
  else if path = "/_dev/" then
    Http.respond
      ~headers:[ ("Content-Type", "text/html; charset=utf-8") ]
      200
      (Overview.overview ~products:t.products ~links:t.links t.sessions t.project t.verdict
         ~compiling:!(t.compiling))
  else if path = "/_dev/findings.json" then
    json
      (Overview.findings
         ?page:(List.assoc_opt "page" (Http.query r.target))
         t.sessions t.project t.verdict)
  else if String.starts_with ~prefix:"/_dev/rules/" path then
    match Option.bind (Result.to_option (Rule_id.of_string (Filename.basename path))) Rule.find with
    | None -> Http.text 404 "Unknown rule."
    | Some rule ->
        Http.text 200 (Rule.summary rule ^ "\n\n" ^ Option.value ~default:"" (Rule.help rule))
  else if path = "/_dev/frames" then Http.respond ~headers:[ ("Location", "/_dev/frames/") ] 301 ""
  else if String.starts_with ~prefix:"/_dev/frames/" path then Frames_view.view t.frames path
  else if not (String.starts_with ~prefix:"/" path) then Http.text 400 "Invalid path."
  else Preview.answer t.served path

let write_head flow status headers =
  Eio.Flow.copy_string
    (Printf.sprintf "HTTP/1.1 %d %s\r\n%sConnection: close\r\n\r\n" status (Http.reason status)
       (String.concat "" (List.map (fun (k, v) -> k ^ ": " ^ v ^ "\r\n") headers)))
    flow

(* One connection: one request, answered, closed; /_dev/events stays open for the change stream. *)
let connection t control flow =
  let r = Eio.Buf_read.of_flow ~max_size:65536 flow in
  let rec head acc = match Eio.Buf_read.line r with "" -> List.rev acc | l -> head (l :: acc) in
  match Http.parse_head (head []) with
  | None -> write_head flow 400 []
  | Some req
    when Http.path_of req.target = "/_dev/events"
         && match req.host with Some h -> Http.local_host ~port:t.port h | None -> false ->
      write_head flow 200 [ ("Content-Type", "text/event-stream"); ("Cache-Control", "no-store") ];
      let s = Eio.Stream.create 16 in
      let page = Option.value ~default:"" (List.assoc_opt "page" (Http.query req.target)) in
      let update l =
        t.listeners <- l;
        Atomic.set t.browsers
          (List.map
             (fun (path, _) ->
               if String.length path > 1 && String.ends_with ~suffix:"/" path then
                 String.sub path 0 (String.length path - 1)
               else path)
             l)
      in
      update ((page, s) :: t.listeners);
      Control.browsers control (List.length t.listeners);
      Fun.protect
        ~finally:(fun () ->
          update (List.filter (fun (_, x) -> x != s) t.listeners);
          Control.browsers control (List.length t.listeners))
        (fun () ->
          Eio.Flow.copy_string ": lfm dev\n\n" flow;
          let rec loop () =
            Eio.Flow.copy_string (Eio.Stream.take s) flow;
            loop ()
          in
          Eio.Fiber.first loop (fun () ->
              try ignore (Eio.Buf_read.any_char r) with End_of_file -> ()))
  | Some req ->
      let resp = answer t req in
      write_head flow resp.status
        (("Content-Length", string_of_int (String.length resp.body)) :: resp.headers);
      if req.meth <> "HEAD" then Eio.Flow.copy_string resp.body flow

let broadcast ?(frames = false) t (c : Preview.change) =
  let data =
    Json.to_string
      (`Assoc
         [
           ("frames", `Bool frames);
           ("reload", `List (List.map (fun p -> `String p) c.reload));
           ("css", `List (List.map (fun p -> `String p) c.css));
         ])
  in
  (* A browser that stopped reading keeps only the newest changes: its queue never blocks the others. *)
  List.iter
    (fun (page, s) ->
      if (not frames) || List.mem page c.reload then (
        if Eio.Stream.length s >= 16 then ignore (Eio.Stream.take_nonblocking s);
        Eio.Stream.add s ("data: " ^ data ^ "\n\n")))
    t.listeners

(* ── The loop ── *)

(* Events name real paths (/private/var, not /var): the root and what is skipped are compared so. *)
let real p = try Unix.realpath p with Unix.Unix_error _ -> p

let skipped project =
  let root = real (State.root project) and out = Lfm_compile.Build.output_dir project in
  let out = Filename.concat root (Filename.basename out) in
  [
    out;
    out ^ ".next";
    out ^ ".old";
    Filename.concat root ".git";
    Filename.concat root "node_modules";
    Filename.concat root "distribution";
    Filename.concat root "_distribution";
  ]

let listen ~sw net port =
  let at p = `Tcp (Eio.Net.Ipaddr.V4.loopback, p) in
  let rec bind p =
    try Eio.Net.listen ~sw ~backlog:64 ~reuse_addr:true net (at p)
    with
    | Unix.Unix_error (EADDRINUSE, _, _)
    | Eio.Io (Eio.Exn.X (Eio_unix.Unix_error (EADDRINUSE, _, _)), _)
    when p <> 0
    ->
      bind (if p = 65535 then 0 else p + 1)
  in
  bind port

type outcome = Served of int | Failed of string

module Watch = Lfm_native.Watch
module R = Lfm_agent.Rpc

let open_browser url =
  let opener = if Sys.file_exists "/usr/bin/open" then "open" else "xdg-open" in
  try ignore (Unix.create_process opener [| opener; url |] Unix.stdin Unix.stdout Unix.stderr)
  with Unix.Unix_error _ -> ()

let session ~par ~root ~url ~log ~control ~open_ ~sw ~clock ~slots ~socket ~skip w t =
  let sessions = t.sessions in
  let install ~first ~writes ~products project v after =
    Option.iter (fun p -> t.project <- p) project;
    t.verdict <- Some v;
    t.products <- products;
    let change =
      match after with
      | None -> { Preview.reload = []; css = [] }
      | Some (input : B.preview) ->
          let names = List.map (fun (o : Lfm_compile.Output.t) -> o.path) in
          t.links <- (names input.downloads, names input.packages, names input.previews);
          let pages = List.map (fun (p : D.page) -> p.path) (Overview.pages t.project) in
          let broken =
            List.concat_map
              (fun (d : Diagnostic.t) ->
                if d.severity <> Severity.Error then []
                else match Sessions.pages sessions d with [] -> pages | l -> l)
              v.findings
            |> List.sort_uniq compare
          in
          let c, changed =
            Prof.stage "preview" (fun () ->
                Preview.update t.served ~first ~output:t.output ~pages ~broken input)
          in
          Sessions.frames sessions writes (List.map (fun (f : B.frame) -> f.path) changed);
          Frames_view.submit t.frames t.served input changed;
          c
    in
    Frames_view.resume t.frames;
    broadcast t change;
    t.reclaim ();
    let line =
      if first then
        Terminal.header ~products:(List.length products) url v
        ^ "  ·  "
        ^ R.mode_name (Control.mode control)
      else Terminal.line ~browsers:(Atomic.get t.browsers) ~root ~writes change v
    in
    let pins = Terminal.pinned ~sessions ~url Lfm_tty.Tty.plain root v in
    Control.log control ~line ~pins;
    Option.iter
      (fun log ->
        Lfm_tty.Log.line log
          ~pin:(Terminal.pinned ~sessions ~url (Lfm_tty.Log.caps log) root v)
          line)
      log;
    if first && open_ then open_browser url
  in
  Served
    (Loop.run ~share:t.share ~par ~root ~sessions ~control ~sw ~clock ~slots ~socket ~skip
       ~compiling:t.compiling ~browsers:t.browsers ~install w)

(* A terminal and a detached child share this entry, already holding the site lock.
   Staying in the root also lets cleanup find the socket after the site is renamed. *)
let run ~ready ~par ~port ~open_ ~log root =
  Unix.chdir root;
  let root = Sys.getcwd () in
  let project =
    if Sys.file_exists "lfm-root.json" then D.Site { root; pages = []; scope = []; components = [] }
    else D.Standalone { products = []; dir = root; path = "/" }
  in
  let skip = skipped project in
  Eio_main.run @@ fun env ->
  Eio.Switch.run @@ fun sw ->
  match listen ~sw (Eio.Stdenv.net env) port with
  | exception Unix.Unix_error (e, _, _) ->
      Failed (Printf.sprintf "cannot listen on 127.0.0.1:%d: %s" port (Unix.error_message e))
  | exception Eio.Io (e, _) ->
      Failed (Fmt.str "cannot listen on 127.0.0.1:%d: %a" port Eio.Exn.pp_err e)
  | listening -> (
      let port = match Eio.Net.listening_addr listening with `Tcp (_, p) -> p | _ -> port in
      let url = Printf.sprintf "http://127.0.0.1:%d" port in
      let origin = match log with None -> Control.Hook | Some _ -> Terminal in
      let mode = Watch_sync.mode (Watch_sync.filesystem root) in
      let control = Control.create ~root ~url ~mode origin in
      let slots = Sockets.reserve ~sw in
      Control.signals control ~sw;
      (* Clear a stale socket before exposing the new service. *)
      R.clear root;
      let watcher =
        match Watch.start ~root ~skip with
        | Ok w -> Ok (Some w)
        | Error _ when mode = Rescan -> Ok None
        | Error why -> Error why
      in
      match watcher with
      | Error e -> Failed ("cannot watch the site: " ^ e)
      | Ok w ->
          Fun.protect ~finally:(fun () -> Option.iter Watch.stop w) @@ fun () ->
          let socket = R.bind root in
          let bound = Fs.identity ".lfm/dev.sock" in
          let cleanup () =
            Unix.close socket;
            (* A replacement dev may already own the new .lfm directory. *)
            if bound <> None && Fs.identity ".lfm/dev.sock" = bound then (
              (try Unix.unlink ".lfm/dev.sock" with Unix.Unix_error _ -> ());
              try Fs.rm_rf ".lfm/frames" with Unix.Unix_error _ | Sys_error _ -> ())
          in
          Fun.protect ~finally:cleanup @@ fun () ->
          let unregister = State.register root in
          Fun.protect ~finally:unregister @@ fun () ->
          Eio.Switch.run @@ fun sw ->
          let share = Share.create ~sw in
          let compiling = ref true in
          let send = ref ignore in
          let frames = Frames_view.start ~share ~sw ~compiling ~notify:(fun p -> !send p) in
          let reclaim =
            Reclaim.start ~slots ~sw ~clock:(Eio.Stdenv.clock env) ~compiling ~par frames
          in
          let t =
            {
              share;
              reclaim;
              project;
              output = Lfm_compile.Build.output_dir project;
              port;
              products = [];
              verdict = None;
              compiling;
              sessions = Sessions.create ~root ~url;
              frames;
              browsers = Atomic.make [];
              links = ([], [], []);
              served = Preview.create ();
              listeners = [];
            }
          in
          (send :=
             fun p ->
               if Frames_view.idle frames then reclaim ();
               broadcast ~frames:true t
                 { reload = [ "/_dev/frames/" ^ B.frame_dir p ^ "/" ]; css = [] });
          Eio.Fiber.fork_daemon ~sw (fun () ->
              Sockets.serve slots listening (fun flow ->
                  try connection t control flow with Eio.Io _ | End_of_file | Failure _ -> ()));
          ready ();
          session ~par ~root ~url ~log ~control ~open_ ~sw ~clock:(Eio.Stdenv.clock env) ~slots
            ~socket ~skip w t)

let%test "binding a busy preview port keeps the first listener and gives the second its own port" =
  Eio_main.run @@ fun env ->
  Eio.Switch.run @@ fun sw ->
  let net = Eio.Stdenv.net env in
  let port l = match Eio.Net.listening_addr l with `Tcp (_, p) -> p | _ -> assert false in
  let first = listen ~sw net 0 in
  let second = listen ~sw net (port first) in
  port first <> port second
