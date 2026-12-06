(* The lock is a kernel record lock (lockf) on .lfm/lock: the kernel releases it when its process
   ends, however it ends, so there is no stale lock to detect and no window in which two processes
   both think they hold it. The file itself stays; it carries the holder's PID only for the message
   while waiting. *)

let holder fd =
  match
    ignore (Unix.lseek fd 0 Unix.SEEK_SET);
    let b = Bytes.create 32 in
    let n = Unix.read fd b 0 32 in
    int_of_string_opt (String.trim (Bytes.sub_string b 0 n))
  with
  | pid -> pid
  | exception Unix.Unix_error _ -> None

let note_pid fd =
  let s = string_of_int (Unix.getpid ()) in
  Unix.ftruncate fd 0;
  ignore (Unix.lseek fd 0 Unix.SEEK_SET);
  ignore (Unix.write_substring fd s 0 (String.length s))

let with_lock ~root ?(on_wait = ignore) ?(timeout = 60.) f =
  let dir = Filename.concat root ".lfm" in
  let file = Filename.concat dir "lock" in
  let fail e = Error (Printf.sprintf "Cannot lock %s: %s." file (Unix.error_message e)) in
  match
    (try Unix.mkdir dir 0o755 with Unix.Unix_error (Unix.EEXIST, _, _) -> ());
    Unix.openfile file [ Unix.O_RDWR; Unix.O_CREAT; Unix.O_CLOEXEC ] 0o644
  with
  | exception Unix.Unix_error (e, _, _) -> fail e
  | fd ->
      let deadline = Unix.gettimeofday () +. timeout in
      let waited = ref false in
      let rec acquire () =
        match Unix.lockf fd Unix.F_TLOCK 0 with
        | () -> Ok ()
        | exception Unix.Unix_error ((Unix.EAGAIN | Unix.EACCES), _, _) ->
            if Unix.gettimeofday () > deadline then
              Error
                (Printf.sprintf "Another compile%s has held %s for %.0f seconds."
                   (match holder fd with
                   | Some pid -> Printf.sprintf " (process %d)" pid
                   | None -> "")
                   file timeout)
            else (
              if not !waited then (
                waited := true;
                on_wait ());
              (try Unix.sleepf 0.02 with Unix.Unix_error (Unix.EINTR, _, _) -> ());
              acquire ())
        | exception Unix.Unix_error (e, _, _) -> fail e
      in
      (* Closing the descriptor releases the lock, on every path. *)
      Fun.protect
        ~finally:(fun () -> try Unix.close fd with Unix.Unix_error _ -> ())
        (fun () ->
          match acquire () with
          | Error e -> Error e
          | Ok () ->
              (try note_pid fd with Unix.Unix_error _ -> ());
              Ok (f ()))

let%test
    "a lock another process holds makes this one wait, and is free once released [budget 1500ms: a \
     helper process holds the lock]" =
  Lfm_testkit.with_temp_dir "lfm-lock" @@ fun root ->
  (* lockf locks are per process, and fork is refused once domains run: python3's fcntl.lockf takes
     the same kind of lock from outside. *)
  Lfm_base.Fs.mkdir_p (Filename.concat root ".lfm");
  let lock = Filename.concat root ".lfm/lock" and held = Filename.concat root "held" in
  let script =
    "import fcntl, sys, time\n\
     f = open(sys.argv[1], 'a+')\n\
     fcntl.lockf(f, fcntl.LOCK_EX)\n\
     open(sys.argv[2], 'w').close()\n\
     time.sleep(0.4)\n"
  in
  let pid =
    Unix.create_process "python3"
      [| "python3"; "-c"; script; lock; held |]
      Unix.stdin Unix.stdout Unix.stderr
  in
  let rec until_held n =
    if n > 0 && not (Sys.file_exists held) then (
      Unix.sleepf 0.01;
      until_held (n - 1))
  in
  until_held 300;
  let waited = ref false in
  let busy = with_lock ~root ~timeout:0.05 ~on_wait:(fun () -> waited := true) (fun () -> ()) in
  let rec reap () =
    try ignore (Unix.waitpid [] pid) with Unix.Unix_error (Unix.EINTR, _, _) -> reap ()
  in
  reap ();
  let free = with_lock ~root ~timeout:0.05 (fun () -> 42) in
  !waited && Result.is_error busy && free = Ok 42

let%test "a missing site folder is an error, not an exception" =
  Result.is_error (with_lock ~root:"/nonexistent/lfm-lock-test" (fun () -> ()))
