open Lfm_base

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
  Lfm_par.iter par Fs.rm_rf jobs;
  Fs.rm_rf p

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
let in_assets path = String.starts_with ~prefix:(assets ^ "/") path

(* An earlier run stopped between its renames leaves the site without its live output, or the live
   output without its _assets/: both are put back before anything else happens. *)
let recover ~dir ~next ~old =
  if (not (Sys.file_exists dir)) && Sys.file_exists old then Sys.rename old dir;
  let live = Filename.concat dir assets and staged = Filename.concat next assets in
  if Sys.file_exists dir && (not (Sys.file_exists live)) && Sys.file_exists staged then
    Sys.rename staged live

(* The new output takes the live one's place: in one step where the system can, else in two renames,
   the old output kept as [old] until the new one is in. *)
let swap ~dir ~next ~old =
  if not (Sys.file_exists dir) then Sys.rename next dir
  else
    match Fs.exchange next dir with
    | Ok () -> Sys.rename next old
    | Error _ ->
        Sys.rename dir old;
        Sys.rename next dir

let publish ?(par = Lfm_par.sequential) ?(keep_rest = false) ~dir (outputs : Build.output list) =
  let next = dir ^ ".next" and old = dir ^ ".old" in
  let live_assets = Filename.concat dir assets and next_assets = Filename.concat next assets in
  let moved = ref false in
  try
    (* Leftovers of an interrupted run are put back or cleared first. *)
    Prof.stage "  clear" (fun () ->
        recover ~dir ~next ~old;
        Fs.rm_rf next;
        Fs.rm_rf old);
    Fs.mkdir_p next;
    (* The previous _assets/ moves over whole, one rename instead of a link per file; only new files
       are added, and a full run drops the ones nothing references any more. *)
    if Sys.file_exists live_assets && Sys.is_directory live_assets then (
      Sys.rename live_assets next_assets;
      moved := true);
    let made = Hashtbl.create 16 in
    let ensure d =
      if not (Hashtbl.mem made d) then (
        Fs.mkdir_p d;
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
        (Fs.files_under dir));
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
              let same = n >= 65536 && size prev = Some n && Fs.read prev = Some b in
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
            Fs.rm_rf (Filename.concat next_assets rel))
        (Fs.files_under next_assets));
    swap ~dir ~next ~old;
    Prof.stage "  drop old" (fun () -> rm_rf_par par old);
    Ok ()
  with (Sys_error _ | Unix.Unix_error _) as e ->
    (* Nothing is published: the live output is put back as it was, its _assets/ included. *)
    (try recover ~dir ~next ~old with Sys_error _ | Unix.Unix_error _ -> ());
    Error
      (match e with
      | Sys_error m -> m
      | Unix.Unix_error (e, _, p) -> p ^ ": " ^ Unix.error_message e
      | _ -> "")

(* ── Tests ── *)

let%fixture bytes path b = { Output.path; body = Bytes b }

let%fixture tree dir =
  List.map
    (fun rel -> (rel, Option.value ~default:"" (Fs.read (Filename.concat dir rel))))
    (Fs.files_under dir)

let%test "a publish replaces the output; unreferenced assets go, nothing is left beside it" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" in
  ignore (publish ~dir [ bytes "index.html" "one"; bytes "_assets/a.css" "a" ]);
  let r = publish ~dir [ bytes "index.html" "two"; bytes "_assets/b.css" "b" ] in
  r = Ok ()
  && tree dir = [ ("_assets/b.css", "b"); ("index.html", "two") ]
  && (not (Sys.file_exists (dir ^ ".next")))
  && not (Sys.file_exists (dir ^ ".old"))

let%test "a targeted publish keeps the rest of the output" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" in
  ignore (publish ~dir [ bytes "a/index.html" "a1"; bytes "b/index.html" "b1" ]);
  publish ~keep_rest:true ~dir [ bytes "a/index.html" "a2" ] = Ok ()
  && tree dir = [ ("a/index.html", "a2"); ("b/index.html", "b1") ]

let%test "a run interrupted between its renames is put back before the next one" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" in
  ignore (publish ~dir [ bytes "index.html" "one"; bytes "_assets/a.css" "a" ]);
  (* Interrupted after the old output moved aside and before the new one moved in. *)
  Sys.rename dir (dir ^ ".old");
  Fs.write_atomic (Filename.concat (dir ^ ".next") "index.html") "half";
  publish ~keep_rest:true ~dir [ bytes "other.html" "x" ] = Ok ()
  && tree dir = [ ("_assets/a.css", "a"); ("index.html", "one"); ("other.html", "x") ]

let%test "a failed publish leaves the live output as it was, its _assets/ included" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" in
  ignore (publish ~dir [ bytes "index.html" "one"; bytes "_assets/a.css" "a" ]);
  (* A file and a folder of the same name cannot both be written. *)
  let r = publish ~dir [ bytes "x" "file"; bytes "x/y" "under it"; bytes "_assets/b.css" "b" ] in
  Result.is_error r && tree dir = [ ("_assets/a.css", "a"); ("index.html", "one") ]
