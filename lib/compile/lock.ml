let alive pid =
  try
    Unix.kill pid 0;
    true
  with
  | Unix.Unix_error (Unix.ESRCH, _, _) -> false
  | Unix.Unix_error _ -> true

let holder file =
  match In_channel.with_open_bin file In_channel.input_all with
  | s -> int_of_string_opt (String.trim s)
  | exception Sys_error _ -> None

let with_lock ~root ?(on_wait = ignore) f =
  let dir = Filename.concat root ".lfm" in
  let file = Filename.concat dir "lock" in
  (try Unix.mkdir dir 0o755 with Unix.Unix_error (Unix.EEXIST, _, _) -> ());
  let waited = ref false in
  let deadline = Unix.gettimeofday () +. 60. in
  let rec acquire () =
    match Unix.openfile file [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL ] 0o644 with
    | fd ->
        let s = string_of_int (Unix.getpid ()) in
        ignore (Unix.write_substring fd s 0 (String.length s));
        Unix.close fd;
        Ok ()
    | exception Unix.Unix_error (Unix.EEXIST, _, _) -> (
        match holder file with
        | Some pid when pid <> Unix.getpid () && alive pid ->
            if Unix.gettimeofday () > deadline then
              Error
                (Printf.sprintf "Another compile (process %d) has held %s for a minute." pid file)
            else (
              if not !waited then (
                waited := true;
                on_wait ());
              Unix.sleepf 0.02;
              acquire ())
        | _ ->
            (* Stale: its process is gone, or it is unreadable. *)
            (try Sys.remove file with Sys_error _ -> ());
            acquire ())
    | exception Unix.Unix_error (e, _, _) ->
        Error (Printf.sprintf "Cannot create %s: %s." file (Unix.error_message e))
  in
  match acquire () with
  | Error e -> Error e
  | Ok () -> Ok (Fun.protect ~finally:(fun () -> try Sys.remove file with Sys_error _ -> ()) f)
