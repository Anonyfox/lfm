let counter = Atomic.make 0

let rec remove p =
  match Unix.lstat p with
  | { st_kind = S_DIR; _ } ->
      Array.iter (fun n -> remove (Filename.concat p n)) (Sys.readdir p);
      Unix.rmdir p
  | _ ->
      (* An encoded file is written read-only; its folder may be read-only too after a test. *)
      Unix.unlink p
  | exception Unix.Unix_error (ENOENT, _, _) -> ()

let with_temp_dir prefix f =
  let d =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "%s-%d-%d" prefix (Unix.getpid ()) (Atomic.fetch_and_add counter 1))
  in
  remove d;
  Unix.mkdir d 0o755;
  Fun.protect ~finally:(fun () -> remove d) (fun () -> f d)
