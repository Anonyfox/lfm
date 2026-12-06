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

(* The old output, deleted on every core: its entries two levels down go in parallel (a site's
   pages sit under group folders), then the emptied folders. *)
let rm_rf_par par p =
  let entries d =
    match Sys.readdir d with
    | a -> Array.to_list a |> List.map (Filename.concat d)
    | exception Sys_error _ -> []
  in
  let is_dir x = try Sys.is_directory x with Sys_error _ -> false in
  let top = entries p in
  let jobs = List.concat_map (fun x -> if is_dir x then entries x else [ x ]) top in
  Lfm_par.iter par rm_rf jobs;
  rm_rf p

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

(* A streamed copy: a video is never held in memory whole. *)
let copy src dst =
  In_channel.with_open_bin src (fun ic ->
      Out_channel.with_open_bin dst (fun oc ->
          let buf = Bytes.create 65536 in
          let rec go () =
            let n = In_channel.input ic buf 0 65536 in
            if n > 0 then (
              Out_channel.output oc buf 0 n;
              go ())
          in
          go ()))

(* A hard link where the filesystem allows one, a copy where it does not. *)
let link_or_copy src dst =
  try Unix.link src dst
  with
  | Unix.Unix_error ((Unix.EXDEV | Unix.EPERM | Unix.EOPNOTSUPP | Unix.EMLINK | Unix.ENOSYS), _, _)
  ->
    copy src dst

let size f = match Unix.stat f with st -> Some st.st_size | exception Unix.Unix_error _ -> None

(* Everything under _assets/ is named by its content: the same name is the same bytes. *)
let assets = "_assets"

let in_assets path =
  String.length path > String.length assets + 1
  && String.sub path 0 (String.length assets + 1) = assets ^ "/"

let publish ?(par = Lfm_par.sequential) ?(keep_rest = false) ~dir (outputs : Build.output list) =
  let next = dir ^ ".next" and old = dir ^ ".old" in
  let live_assets = Filename.concat dir assets and next_assets = Filename.concat next assets in
  let moved = ref false in
  try
    (* Leftovers of an interrupted run are cleared first. *)
    Prof.stage "  clear" (fun () ->
        rm_rf next;
        rm_rf old);
    mkdir_p next;
    (* The previous _assets/ moves over whole, one rename instead of a link per file; only new files
       are added, and a full run drops the ones nothing references any more. *)
    if Sys.file_exists live_assets && Sys.is_directory live_assets then (
      Sys.rename live_assets next_assets;
      moved := true);
    let made = Hashtbl.create 16 in
    let ensure d =
      if not (Hashtbl.mem made d) then (
        mkdir_p d;
        Hashtbl.replace made d ())
    in
    (* A targeted run keeps the rest of the site's output (6.3). *)
    if keep_rest && Sys.file_exists dir then (
      let fresh = Hashtbl.create 64 in
      List.iter (fun (o : Build.output) -> Hashtbl.replace fresh o.path ()) outputs;
      List.iter
        (fun rel ->
          if not (Hashtbl.mem fresh rel) then (
            let dst = Filename.concat next rel in
            ensure (Filename.dirname dst);
            link_or_copy (Filename.concat dir rel) dst))
        (files_under dir ""));
    (* Large unchanged files are linked, not rewritten (C3). Small ones are cheaper to write than to
       compare; images come from the .lfm/ cache by key and are linked from there. *)
    (* Folders first, then every file in parallel: the writes share nothing. *)
    let todo =
      List.filter
        (fun (o : Build.output) ->
          not (!moved && in_assets o.path && Sys.file_exists (Filename.concat next o.path)))
        outputs
    in
    List.iter
      (fun (o : Build.output) -> ensure (Filename.dirname (Filename.concat next o.path)))
      todo;
    Prof.stage "  writes" @@ fun () ->
    Lfm_par.iter par
      (fun (o : Build.output) ->
        let f = Filename.concat next o.path in
        begin
          let prev = Filename.concat dir o.path in
          match o.body with
          | Bytes b ->
              let n = String.length b in
              let same = n >= 65536 && size prev = Some n && read prev = Some b in
              if same then link_or_copy prev f else write f b
          | Link src -> link_or_copy src f
          | Copy src -> copy src f
        end)
      todo;
    if !moved && not keep_rest then (
      let wanted = Hashtbl.create 64 in
      List.iter (fun (o : Build.output) -> Hashtbl.replace wanted o.path ()) outputs;
      List.iter
        (fun rel ->
          if not (Hashtbl.mem wanted (Filename.concat assets rel)) then
            rm_rf (Filename.concat next_assets rel))
        (files_under next_assets ""));
    if Sys.file_exists dir then Sys.rename dir old;
    Sys.rename next dir;
    Prof.stage "  drop old" (fun () -> rm_rf_par par old);
    Ok ()
  with (Sys_error _ | Unix.Unix_error _) as e ->
    (* Nothing is published: the live output gets its _assets/ back. *)
    (if !moved && Sys.file_exists next_assets && not (Sys.file_exists live_assets) then
       try Sys.rename next_assets live_assets with Sys_error _ -> ());
    Error
      (match e with
      | Sys_error m -> m
      | Unix.Unix_error (e, _, p) -> p ^ ": " ^ Unix.error_message e
      | _ -> "")
