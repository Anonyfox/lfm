(* A site runs one batch at a time. The event loop never waits for a slot:
   only the compiler and drawing threads enter here. *)
type t = { fd : Unix.file_descr; lock : Mutex.t; cores : int; cap : int; mutable width : int }

external open_ : string -> Unix.file_descr = "lfm_share_open"
external close : string -> Unix.file_descr -> unit = "lfm_share_close"
external take : Unix.file_descr -> int -> int -> bool -> int = "lfm_share_take"
external release : Unix.file_descr -> unit = "lfm_share_release"

let create ~sw =
  let file = Lfm_agent.State.shared "cpu" in
  let fd = open_ file in
  Eio.Switch.on_release sw (fun () -> close file fd);
  let cores = Domain.recommended_domain_count () in
  let cap =
    match Option.bind (Sys.getenv_opt "LFM_DOMAINS") int_of_string_opt with
    | Some n when n > 0 -> min cores n
    | _ -> cores
  in
  { fd; lock = Mutex.create (); cores; cap; width = 0 }

let renew t ~waiting =
  if t.width > 0 then (
    release t.fd;
    t.width <- 0);
  let n = take t.fd t.cores t.cap waiting in
  t.width <- n;
  Lfm_native.width n;
  Lfm_par.limit n;
  n

let run t ~waiting f =
  Mutex.protect t.lock @@ fun () ->
  Fun.protect ~finally:(fun () ->
      if t.width > 0 then release t.fd;
      t.width <- 0)
  @@ fun () ->
  ignore (renew t ~waiting);
  f ()

let%test "another site holds two of four cores until it exits [budget 1500ms: external lock holder]"
    =
  if Sys.command "command -v python3 >/dev/null 2>&1" <> 0 then true
  else
    Lfm_testkit.with_temp_dir "cpu" @@ fun d ->
    let file = Filename.concat d "cpu" in
    let with_share f =
      let fd = open_ file in
      Fun.protect ~finally:(fun () -> close file fd) (fun () -> f fd)
    in
    let test fd =
      let grant high =
        let n = take fd 4 4 high in
        release fd;
        n
      in
      let child =
        let code =
          {|import fcntl, sys
f = open(sys.argv[1], 'r+')
fcntl.lockf(f, fcntl.LOCK_SH, 1, 1)
fcntl.lockf(f, fcntl.LOCK_EX, 2, 3)
fcntl.lockf(f, fcntl.LOCK_EX, 1, 7)
print('ready', flush=True)
sys.stdin.read()
|}
        in
        let pipes = Unix.open_process_args "python3" [| "python3"; "-c"; code; file |] in
        Fun.protect ~finally:(fun () -> ignore (Unix.close_process pipes)) @@ fun () ->
        input_line (fst pipes) = "ready" && grant true = 2 && grant false = 1
      in
      child && grant false = 4 && grant true = 4
    in
    with_share test && not (Sys.file_exists file)
