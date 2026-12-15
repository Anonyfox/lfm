(* native/rust/src/watch.rs. *)
open Engine

type t = { id : int; ready : Unix.file_descr }

(* Unix descriptors are native file numbers, here borrowed from the Rust watch. *)
external descriptor : int -> Unix.file_descr = "%identity"

let ready t = t.ready

let start ~root ~skip =
  let w = Frame.writer () in
  let request =
    Frame.encode w
      (`Assoc [ ("root", `String root); ("skip", `List (List.map (fun s -> `String s) skip)) ])
  in
  call "the file watcher" watch_start request (fun v _ ->
      { id = int "id" v; ready = descriptor (int "fd" v) })

let next ?(timeout = 1.0) ?(quiet = 0.02) t =
  let w = Frame.writer () in
  let request =
    Frame.encode w
      (`Assoc
         [
           ("id", `Int t.id);
           ("timeout_ms", `Int (int_of_float (timeout *. 1000.)));
           ("quiet_ms", `Int (int_of_float (quiet *. 1000.)));
         ])
  in
  call "the file watcher" watch_next request (fun v _ ->
      List.map (function `String s -> s | _ -> malformed "path") (list "paths" v))

let drain t = next ~timeout:0. ~quiet:0. t

external number : Unix.file_descr -> int = "%identity"

(* An exclusive create already queues the inotify event. On kqueue arm the
   actual file before writing. Retain the fd until the wait finishes. *)
let with_cookie t path wait =
  let fd = Unix.openfile path [ O_CLOEXEC; O_WRONLY; O_CREAT; O_EXCL ] 0o600 in
  let register name =
    let w = Frame.writer () in
    let frame =
      Frame.encode w
        (`Assoc
           [
             ("id", `Int t.id);
             ("timeout_ms", `Int 0);
             ("quiet_ms", `Int 0);
             ("cookie", `List [ `Int (number fd); `String name ]);
           ])
    in
    call "the file watcher" watch_next frame (fun _ _ -> ())
  in
  Fun.protect ~finally:(fun () ->
      ignore (register "");
      Unix.close fd;
      try Unix.unlink path with Unix.Unix_error (ENOENT, _, _) -> ())
  @@ fun () ->
  match register path with
  | Error _ -> false
  | Ok () -> Unix.single_write_substring fd "!" 0 1 = 1 && wait ()

let stop t =
  let w = Frame.writer () in
  ignore
    (call "the file watcher" watch_stop
       (Frame.encode w (`Assoc [ ("id", `Int t.id) ]))
       (fun _ _ -> ()))

(* ── Tests: through the real archive ── *)

let%test
    "a change under the site is seen once, coalesced; the skipped folder is not [budget 1500ms: \
     file events]" =
  Lfm_testkit.with_temp_dir "lfm-watch" @@ fun d ->
  let d = Unix.realpath d in
  let out = Filename.concat d "output" in
  Lfm_base.Fs.mkdir_p out;
  Lfm_base.Fs.write_atomic (Filename.concat d "a.html") "1";
  match start ~root:d ~skip:[ out ] with
  | Error _ -> false
  | Ok t -> (
      Lfm_base.Fs.write_atomic (Filename.concat out "x.html") "skipped";
      Lfm_base.Fs.write_atomic (Filename.concat d "a.html") "2";
      Lfm_base.Fs.write_atomic (Filename.concat d "b.css") "3";
      let first = next ~timeout:1.0 t in
      ignore (Lfm_base.Fs.read (Filename.concat d "a.html"));
      let quiet = next ~timeout:0.1 t in
      (* The rename replaced the inode. The next in-place write must still be watched. *)
      Out_channel.with_open_bin (Filename.concat d "a.html") (fun oc -> output_string oc "4");
      let again = next ~timeout:0.5 t in
      stop t;
      let has f =
        match first with
        | Ok l -> List.exists (fun p -> Filename.basename p = f) l
        | Error _ -> false
      in
      has "a.html" && has "b.css"
      && (match first with
        | Ok l -> not (List.exists (fun p -> Lfm_base.Fs.is_under ~dir:out p) l)
        | Error _ -> false)
      && quiet = Ok []
      && match again with Ok paths -> List.mem (Filename.concat d "a.html") paths | _ -> false)
