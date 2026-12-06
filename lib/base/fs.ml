let read f = try Some (In_channel.with_open_bin f In_channel.input_all) with Sys_error _ -> None

let rec mkdir_p d =
  if d <> "" && d <> "." && d <> "/" && not (Sys.file_exists d) then (
    mkdir_p (Filename.dirname d);
    (* Another domain or process may have made it meanwhile. *)
    try Sys.mkdir d 0o755 with Sys_error _ when Sys.file_exists d -> ())

(* Unique per process and domain, so parallel writers of the same target never share a temp file. *)
let tmp_name target = Printf.sprintf "%s.%d.%d.tmp" target (Unix.getpid ()) (Domain.self () :> int)

let write_atomic f s =
  mkdir_p (Filename.dirname f);
  let tmp = tmp_name f in
  Out_channel.with_open_bin tmp (fun oc -> Out_channel.output_string oc s);
  try Sys.rename tmp f
  with e ->
    (try Sys.remove tmp with Sys_error _ -> ());
    raise e

let rec rm_rf p =
  match Unix.lstat p with
  | { st_kind = S_DIR; _ } ->
      Array.iter (fun n -> rm_rf (Filename.concat p n)) (Sys.readdir p);
      Unix.rmdir p
  | _ -> Unix.unlink p
  | exception Unix.Unix_error (ENOENT, _, _) -> ()

let files_under dir =
  let rec go rel acc =
    let p = if rel = "" then dir else Filename.concat dir rel in
    match Sys.readdir p with
    | names ->
        Array.fold_left
          (fun acc n ->
            let r = if rel = "" then n else Filename.concat rel n in
            match Unix.lstat (Filename.concat dir r) with
            | { st_kind = S_DIR; _ } -> go r acc
            | _ -> r :: acc
            | exception Unix.Unix_error _ -> acc)
          acc names
    | exception Sys_error _ -> acc
  in
  List.sort compare (go "" [])

let counter = Atomic.make 0

let with_temp_dir prefix f =
  let d =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "%s-%d-%d" prefix (Unix.getpid ()) (Atomic.fetch_and_add counter 1))
  in
  rm_rf d;
  mkdir_p d;
  Fun.protect ~finally:(fun () -> rm_rf d) (fun () -> f d)

let%test "write, list, remove" =
  with_temp_dir "lfm-fs" (fun d ->
      write_atomic (Filename.concat d "a/b/c.txt") "x";
      write_atomic (Filename.concat d "a/d.txt") "y";
      files_under d = [ "a/b/c.txt"; "a/d.txt" ]
      && read (Filename.concat d "a/d.txt") = Some "y"
      &&
      (rm_rf (Filename.concat d "a");
       files_under d = []))
