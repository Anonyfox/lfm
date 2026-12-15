(* flock belongs to the open file description. The starter can pass the same lock through
   exec, and only the last close releases it, including on a crash. *)
type failure = Busy of string | Cannot_open of string

external claim : Unix.file_descr -> bool = "lfm_try_flock"

let path root = Filename.concat root ".lfm/lock"

let with_descriptor ~file ~what ~on_wait ~timeout f =
  let cannot e =
    Error (Cannot_open (Printf.sprintf "Cannot lock %s: %s." file (Unix.error_message e)))
  in
  match
    (try Lfm_base.Fs.mkdir_p (Filename.dirname file) with Sys_error _ -> ());
    Unix.openfile file [ Unix.O_RDWR; Unix.O_CREAT; Unix.O_CLOEXEC ] 0o644
  with
  | exception Unix.Unix_error (e, _, _) -> cannot e
  | fd ->
      Fun.protect ~finally:(fun () -> Unix.close fd) @@ fun () ->
      let deadline = Unix.gettimeofday () +. timeout in
      let rec take first =
        match claim fd with
        | exception Unix.Unix_error (e, _, _) -> cannot e
        | true -> Ok (f fd)
        | false ->
            let left = deadline -. Unix.gettimeofday () in
            if left <= 0. then
              Error
                (Busy (Printf.sprintf "Another %s has held %s for %.0f seconds." what file timeout))
            else (
              if first then on_wait ();
              (try Unix.sleepf (min left 0.02) with Unix.Unix_error (EINTR, _, _) -> ());
              take false)
      in
      take true

let with_file ~file ~what ?(on_wait = ignore) ?(timeout = 60.) f =
  with_descriptor ~file ~what ~on_wait ~timeout (fun _ -> f ())

let with_lock ~root ?on_wait ?timeout f =
  with_file ~file:(path root) ~what:"compile" ?on_wait ?timeout f

let try_start ~root f =
  with_descriptor ~file:(path root) ~what:"compile" ~timeout:0. ~on_wait:ignore f

let inherited ~root fd =
  let st = Unix.fstat fd in
  Unix.set_close_on_exec fd;
  Lfm_base.Fs.identity (path root) = Some (st.st_dev, st.st_ino) && claim fd

let%test
    "a lock another process holds makes this one wait, and is free once released [budget 1500ms: a \
     helper process holds the lock]" =
  (* Fork is refused once domains run: python3's fcntl.flock takes
     the same kind of lock from outside. Without python3 there is no second process to hold it. *)
  if Sys.command "command -v python3 >/dev/null 2>&1" <> 0 then (
    prerr_endline "  note: python3 is not installed; the cross-process lock test did not run";
    true)
  else
    Lfm_testkit.with_temp_dir "lfm-lock" @@ fun root ->
    Lfm_base.Fs.mkdir_p (Filename.concat root ".lfm");
    let script =
      "import fcntl, sys\n\
       f = open(sys.argv[1], 'a+')\n\
       fcntl.flock(f, fcntl.LOCK_EX)\n\
       print('locked', flush=True)\n\
       sys.stdin.read()\n"
    in
    (* The child holds the lock from its acknowledgement through EOF on its input.
       Closing both channels also waits for it, even if an assertion fails. *)
    let channels = Unix.open_process_args "python3" [| "python3"; "-c"; script; path root |] in
    let waited = ref false in
    let busy =
      Fun.protect ~finally:(fun () -> ignore (Unix.close_process channels)) @@ fun () ->
      let input, _ = channels in
      let ready, _, _ = Unix.select [ Unix.descr_of_in_channel input ] [] [] 3. in
      if ready = [] || input_line input <> "locked" then failwith "lock helper did not start";
      with_lock ~root ~timeout:0.05 ~on_wait:(fun () -> waited := true) (fun () -> ())
    in
    let free = with_lock ~root ~timeout:0.05 (fun () -> 42) in
    !waited && (match busy with Error (Busy _) -> true | _ -> false) && free = Ok 42

let%test "a missing site folder is an error, not an exception" =
  match with_lock ~root:"/nonexistent/lfm-lock-test" (fun () -> ()) with
  | Error (Cannot_open _) -> true
  | _ -> false

let%test "a separate descriptor in this process also waits" =
  Lfm_testkit.with_temp_dir "lfm-lock" @@ fun root ->
  let inner = ref None in
  let outer =
    with_lock ~root (fun () -> inner := Some (with_lock ~root ~timeout:0. (fun () -> ())))
  in
  outer = Ok ()
  && (match !inner with Some (Error (Busy _)) -> true | _ -> false)
  && with_lock ~root (fun () -> 1) = Ok 1
