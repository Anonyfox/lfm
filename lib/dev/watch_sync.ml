open Lfm_base
module R = Lfm_agent.Rpc
module Watch = Lfm_native.Watch

external filesystem : string -> string = "lfm_fs_type"

let mode name : R.watch_mode =
  match String.lowercase_ascii name with
  | "apfs" | "hfs" | "ext4" | "xfs" | "btrfs" | "tmpfs" | "zfs" | "f2fs" -> Events
  | _ -> Rescan

type source = {
  ready : Unix.file_descr;
  drain : unit -> (string list, string) result;
  cookie : string -> (unit -> bool) -> bool;
}

let source w =
  { ready = Watch.ready w; drain = (fun () -> Watch.drain w); cookie = Watch.with_cookie w }

(* All consumers use the same drain. A compile finishing while a hook is
   waiting may be the one that sees the cookie. Publish the entire batch of
   changes before waking any client, regardless of sorting or coalescing. *)
type t = {
  state : string;
  source : source option;
  waiting : (string, unit Eio.Promise.u) Hashtbl.t;
  urgent : Eio.Condition.t;
  mutable serial : int;
}

let create ~state source =
  { state; source; waiting = Hashtbl.create 4; urgent = Eio.Condition.create (); serial = 0 }

let drain t ~change =
  match t.source with
  | None -> Ok ()
  | Some source ->
      Result.map
        (fun paths ->
          let internal, inputs = List.partition (Fs.is_under ~dir:t.state) paths in
          List.iter change inputs;
          List.iter
            (fun path ->
              match Hashtbl.find_opt t.waiting path with
              | None -> ()
              | Some reply ->
                  Hashtbl.remove t.waiting path;
                  Eio.Promise.resolve reply ())
            internal)
        (source.drain ())

let pump t ~clock ~consume =
  match t.source with
  | None -> ()
  | Some source ->
      while true do
        Eio_unix.await_readable source.ready;
        if Hashtbl.length t.waiting = 0 then
          Eio.Fiber.first
            (fun () -> Eio.Time.sleep clock 0.012)
            (fun () ->
              Eio.Condition.loop_no_mutex t.urgent (fun () ->
                  if Hashtbl.length t.waiting > 0 then Some () else None));
        consume ()
      done

(* Every request has its own exclusive filename. Never reuse a timed-out
   name: its event may still be queued when the next check starts. *)
let barrier t ~clock =
  match t.source with
  | None -> false
  | Some source -> (
      t.serial <- t.serial + 1;
      let path =
        Filename.concat t.state (Printf.sprintf "cookie-%d-%d" (Unix.getpid ()) t.serial)
      in
      let seen, reply = Eio.Promise.create () in
      Hashtbl.add t.waiting path reply;
      Fun.protect ~finally:(fun () -> Hashtbl.remove t.waiting path) @@ fun () ->
      try
        source.cookie path (fun () ->
            Eio.Condition.broadcast t.urgent;
            Eio.Time.with_timeout_exn clock 2. (fun () -> Eio.Promise.await seen);
            true)
      with
      | Eio.Time.Timeout ->
          Prof.count "cookie timeouts" 1;
          false
      | Unix.Unix_error _ | Sys_error _ -> false)

let check t ~clock ~mode ~drain ~rescan (r : R.request) =
  let scan =
    match (mode, r.action, r.files) with
    | R.Events, Check Compile, _ | Events, Check (Hook | Gate), [] -> not (barrier t ~clock)
    | Events, _, _ -> false
    | (Rescan | Unknown), _, _ -> true
  in
  drain ();
  if scan then (
    Prof.count "watch rescans" 1;
    rescan ())

let%test "only known local filesystems trust events" =
  List.for_all
    (fun fs -> mode fs = R.Events)
    [ "apfs"; "hfs"; "ext4"; "xfs"; "tmpfs"; "btrfs"; "zfs" ]
  && List.for_all
       (fun fs -> mode fs = R.Rescan)
       [
         "nfs";
         "smbfs";
         "cifs";
         "afpfs";
         "webdav";
         "fuse";
         "macfuse";
         "osxfuse";
         "9p";
         "virtiofs";
         "vboxsf";
         "unknown";
         "newfs";
       ]

let%test "concurrent checks cannot use another cookie or a timed-out event" =
  Eio_main.run @@ fun env ->
  Eio.Switch.run @@ fun sw ->
  let clock = Eio.Stdenv.clock env in
  let paths = ref [] and sent = Eio.Stream.create 3 in
  let timeout = ref true in
  let cookie path wait =
    Eio.Stream.add sent path;
    if !timeout then (
      timeout := false;
      raise Eio.Time.Timeout)
    else wait ()
  in
  let t =
    create ~state:"/site/.lfm" (Some { ready = Unix.stdin; drain = (fun () -> Ok !paths); cookie })
  in
  let deliver path =
    paths := [ path ];
    Result.get_ok (drain t ~change:(fun _ -> failwith "cookie was an edit"))
  in
  let first = barrier t ~clock in
  let old = Eio.Stream.take sent in
  let ask () = Eio.Fiber.fork_promise ~sw (fun () -> barrier t ~clock) in
  let a = ask () in
  let one = Eio.Stream.take sent in
  let b = ask () in
  let two = Eio.Stream.take sent in
  deliver old;
  let both = Hashtbl.length t.waiting = 2 in
  deliver one;
  let only_b = Hashtbl.mem t.waiting two && Eio.Promise.await_exn a in
  deliver two;
  (not first) && both && only_b && Eio.Promise.await_exn b

let%test
    "immediate unnamed checks see 200 atomic saves and in-place writes, including new subtrees \
     [budget 1500ms: 200 native barriers and memo validations]" =
  Lfm_testkit.with_temp_dir "lfm-cookies" @@ fun d ->
  let root = Unix.realpath d in
  let state = Filename.concat root ".lfm" in
  Fs.mkdir_p state;
  Unix.symlink state (Filename.concat root "state-alias");
  let w = Result.get_ok (Watch.start ~root ~skip:[]) in
  Fun.protect ~finally:(fun () ->
      Watch.stop w;
      Stage.forget root)
  @@ fun () ->
  Eio_main.run @@ fun env ->
  Eio.Switch.run @@ fun sw ->
  let clock = Eio.Stdenv.clock env in
  let t = create ~state (Some (source w)) in
  let changes = ref [] in
  let change path = changes := path :: !changes in
  let consume () = Result.get_ok (drain t ~change) in
  Eio.Fiber.fork_daemon ~sw (fun () ->
      pump t ~clock ~consume;
      `Stop_daemon);
  let memo = Stage.create () in
  let file = Filename.concat root "new/sub/page.html" in
  let read () =
    Stage.run ~scope:root ~ambient:(Stage.ambient ~date:"" ~options:[]) @@ fun () ->
    Stage.snapshot (Snapshot.events ~root ~skip:[ state ] !changes);
    changes := [];
    Stage.get memo file () (fun () -> Fs.read file)
  in
  assert (read () = None);
  for n = 1 to 200 do
    let expected = string_of_int n in
    if n = 1 then Fs.write_atomic (Filename.concat root "new/other.txt") "sibling";
    if n mod 2 = 1 then Fs.write_atomic file expected
    else Out_channel.with_open_bin file (fun oc -> output_string oc expected);
    check t ~clock ~mode:R.Events ~drain:consume
      ~rescan:(fun () -> failwith "missing cookie")
      (R.request (Check Hook));
    if
      List.exists
        (fun path ->
          Fs.is_under ~dir:state path || Fs.is_under ~dir:(Filename.concat root "state-alias") path)
        !changes
      || read () <> Some expected
    then failwith ("stale answer " ^ expected)
  done;
  Sys.readdir state = [||]

let%test
    "a live cookie changes neither the source digest, findings nor published bytes [budget 500ms: \
     two complete one-page builds]" =
  let open Lfm_agent in
  let open Lfm_compile in
  Testsite.with_state @@ fun d ->
  let root = Testsite.site (Unix.realpath d) in
  let state = Filename.concat root ".lfm" in
  Fs.mkdir_p state;
  let path = Filename.concat state "cookie-live" in
  let snapshot () =
    let project = Result.get_ok (Lfm_site.Discover.discover Project.fs root) in
    let digest = Sources.digest project in
    let result = Build.compile project in
    let bytes = List.map (fun (o : Output.t) -> (o.path, Output.read o.body)) result.outputs in
    (digest, result.findings, bytes)
  in
  let before = snapshot () in
  let _, findings, outputs = before in
  let w = Result.get_ok (Watch.start ~root ~skip:[]) in
  Fun.protect ~finally:(fun () ->
      Watch.stop w;
      Stage.forget root)
  @@ fun () ->
  let visible = Watch.with_cookie w path (fun () -> Sys.file_exists path && snapshot () = before) in
  (not
     (List.exists
        (fun (d : Diagnostic.t) ->
          d.severity = Severity.Error || Text.contains d.message "cookie-live")
        findings))
  && outputs <> [] && visible
  && not (Sys.file_exists path)
