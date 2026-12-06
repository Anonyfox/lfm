let rec mkdir_p d =
  if d <> "" && d <> "." && d <> "/" && not (Sys.file_exists d) then (
    mkdir_p (Filename.dirname d);
    Sys.mkdir d 0o755)

let rec rm_rf p =
  match Sys.is_directory p with
  | true ->
      Array.iter (fun n -> rm_rf (Filename.concat p n)) (Sys.readdir p);
      Sys.rmdir p
  | false -> Sys.remove p
  | exception Sys_error _ -> ()

(* Every file under a folder, as paths relative to it. *)
let rec files_under base rel =
  let p = if rel = "" then base else Filename.concat base rel in
  match Sys.is_directory p with
  | true ->
      Array.to_list (Sys.readdir p)
      |> List.concat_map (fun n -> files_under base (if rel = "" then n else Filename.concat rel n))
  | false -> [ rel ]
  | exception Sys_error _ -> []

let read f = try Some (In_channel.with_open_bin f In_channel.input_all) with Sys_error _ -> None
let write f bytes = Out_channel.with_open_bin f (fun oc -> Out_channel.output_string oc bytes)

(* A hard link where the filesystem allows one, a copy where it does not. *)
let link_or_copy src dst =
  try Unix.link src dst
  with
  | Unix.Unix_error ((Unix.EXDEV | Unix.EPERM | Unix.EOPNOTSUPP | Unix.EMLINK | Unix.ENOSYS), _, _)
  -> (
    match read src with Some b -> write dst b | None -> ())

let publish ?(keep_rest = false) ~dir (outputs : Build.output list) =
  let next = dir ^ ".next" and old = dir ^ ".old" in
  try
    (* Leftovers of an interrupted run are cleared first. *)
    rm_rf next;
    rm_rf old;
    mkdir_p next;
    (* A targeted run keeps the rest of the site's output (6.3). *)
    if keep_rest && Sys.file_exists dir then (
      let fresh = Hashtbl.create 64 in
      List.iter (fun (o : Build.output) -> Hashtbl.replace fresh o.path ()) outputs;
      List.iter
        (fun rel ->
          if not (Hashtbl.mem fresh rel) then (
            let dst = Filename.concat next rel in
            mkdir_p (Filename.dirname dst);
            link_or_copy (Filename.concat dir rel) dst))
        (files_under dir ""));
    (* Large unchanged files are linked, not rewritten (C3). Small ones are cheaper to write than to
       compare; images come from the .lfm/ cache by key and are linked from there. *)
    List.iter
      (fun (o : Build.output) ->
        let f = Filename.concat next o.path in
        mkdir_p (Filename.dirname f);
        let prev = Filename.concat dir o.path in
        let n = String.length o.bytes in
        let same =
          n >= 65536
          && (match Unix.stat prev with
            | st -> st.st_size = n
            | exception Unix.Unix_error _ -> false)
          && read prev = Some o.bytes
        in
        if same then link_or_copy prev f else write f o.bytes)
      outputs;
    if Sys.file_exists dir then Sys.rename dir old;
    Sys.rename next dir;
    rm_rf old;
    Ok ()
  with
  | Sys_error e -> Error e
  | Unix.Unix_error (e, _, p) -> Error (p ^ ": " ^ Unix.error_message e)
