open Lfm_base

(* The old output, deleted on every core: its entries two levels down go in parallel (a site's
   pages sit under group folders), then the emptied folders. Nothing here follows a symlink: a link
   is removed, never what it points at. *)
let rm_rf_par par p =
  let entries d =
    match Sys.readdir d with
    | a -> Array.to_list a |> List.map (Filename.concat d)
    | exception Sys_error _ -> []
  in
  let is_dir x =
    match Unix.lstat x with
    | { st_kind = S_DIR; _ } -> true
    | _ | (exception Unix.Unix_error _) -> false
  in
  let top = if is_dir p then entries p else [] in
  let jobs = List.concat_map (fun x -> if is_dir x then entries x else [ x ]) top in
  Lfm_par.iter ~light:true par Fs.rm_rf jobs;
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

(* Everything under _assets/ is named by its content: the same name and size is the same file. *)
let assets = Output.assets
let in_assets path = String.starts_with ~prefix:(assets ^ "/") path

(* Where the new output is built. Beside the live folder, normally: it then replaces the folder whole.
   Inside it when the folder is a mount point (a Docker volume, a mounted deploy share), which cannot
   be renamed: the folder stays, and its entries are swapped one level down. *)
type layout = Beside | Inside

(* The mount points /proc/self/mountinfo lists (Linux), its octal escapes undone: the fifth field of
   each line. A bind mount from the same filesystem shares its parent's device, so only this list
   shows it. *)
let mounts_of text =
  let unescape s =
    let b = Buffer.create (String.length s) in
    let n = String.length s in
    let rec go i =
      if i < n then
        if
          s.[i] = '\\'
          && i + 3 < n
          && String.for_all (function '0' .. '7' -> true | _ -> false) (String.sub s (i + 1) 3)
        then (
          Buffer.add_char b (Char.chr (int_of_string ("0o" ^ String.sub s (i + 1) 3) land 255));
          go (i + 4))
        else (
          Buffer.add_char b s.[i];
          go (i + 1))
    in
    go 0;
    Buffer.contents b
  in
  List.filter_map
    (fun line ->
      match String.split_on_char ' ' line with
      | _ :: _ :: _ :: _ :: point :: _ -> Some (unescape point)
      | _ -> None)
    (String.split_on_char '\n' text)

let mount_point ?(mountinfo = "/proc/self/mountinfo") dir =
  (match (Unix.lstat dir, Unix.stat (Filename.dirname dir)) with
    | d, p -> d.st_dev <> p.st_dev
    | exception Unix.Unix_error _ -> false)
  ||
  match (Fs.read mountinfo, Unix.realpath dir) with
  | Some text, real -> List.mem real (mounts_of text)
  | None, _ -> false
  | exception Unix.Unix_error _ -> false

let places layout dir =
  match layout with
  | Beside -> (dir ^ ".next", dir ^ ".old")
  | Inside -> (Filename.concat dir ".lfm-next", Filename.concat dir ".lfm-old")

let ours name = name = ".lfm-next" || name = ".lfm-old"
let entries d = match Sys.readdir d with a -> Array.to_list a | exception Sys_error _ -> []

(* An earlier run stopped midway is put back before anything else happens: beside, the live folder
   moved aside and not yet replaced; inside, entries moved out and not yet all replaced. *)
let recover layout ~dir ~old =
  match layout with
  | Beside -> if (not (Sys.file_exists dir)) && Sys.file_exists old then Sys.rename old dir
  | Inside ->
      if Sys.file_exists old then
        List.iter
          (fun n ->
            let live = Filename.concat dir n in
            if not (Sys.file_exists live) then Sys.rename (Filename.concat old n) live)
          (entries old)

(* The new output takes the live one's place: in one step where the system can, else in two renames
   with the old kept until the new one is in; inside a mount point, entry by entry. Answers where the
   old output now is, to be dropped. *)
let swap ?(rename = Sys.rename) ~exchange layout ~dir ~next ~old =
  match layout with
  | Inside ->
      Fs.mkdir_p old;
      List.iter
        (fun n -> if not (ours n) then Sys.rename (Filename.concat dir n) (Filename.concat old n))
        (entries dir);
      (* A rename that fails midway takes back the new entries already in, so the old ones can all
         return: never half of each. *)
      let moved = ref [] in
      (try
         List.iter
           (fun n ->
             rename (Filename.concat next n) (Filename.concat dir n);
             moved := n :: !moved)
           (entries next)
       with e ->
         let bt = Printexc.get_raw_backtrace () in
         List.iter
           (fun n ->
             try Sys.rename (Filename.concat dir n) (Filename.concat next n)
             with Sys_error _ -> ())
           !moved;
         Printexc.raise_with_backtrace e bt);
      Unix.rmdir next;
      old
  | Beside -> (
      if not (Sys.file_exists dir) then (
        Sys.rename next dir;
        old)
      else
        match exchange next dir with
        (* The new output is live: the old one sits at [next] now, and goes from there. *)
        | Ok () -> next
        | Error _ -> (
            Sys.rename dir old;
            try
              Sys.rename next dir;
              old
            with e ->
              let bt = Printexc.get_raw_backtrace () in
              Sys.rename old dir;
              Printexc.raise_with_backtrace e bt))

let message = function
  | Sys_error m -> m
  | Unix.Unix_error (e, _, p) -> p ^ ": " ^ Unix.error_message e
  | e -> Printexc.to_string e

(* A file ships only as the compile took it: one written since (an agent's edit mid-compile) would
   be bytes nothing checked, so the publish stops and the output stays the last good one. Checked
   before and after the copy, so a write during it is caught too. *)
let shipped ?linked (f : Output.file) ship =
  let changed () = raise (Sys_error (f.src ^ " changed while lfm compiled it; compile again")) in
  if not (Output.unchanged ?linked f) then changed ();
  ship ();
  if not (Output.unchanged ?linked f) then changed ()

(* One file into a folder being built, beside or in place of the live output [dir]. A large file
   the live output already has is linked from there, not written again (C3): an asset at the size
   this run expects (its name is its content), any other with the same bytes. Small files are
   cheaper to write than to link (measured: a 150-page site's writes take 15 ms written, 45 ms
   linked), a small cached file included: it is copied, a large one linked. *)
let put ~dir ~into (o : Build.output) =
  let f = Filename.concat into o.path and prev = Filename.concat dir o.path in
  let expected =
    match o.body with Bytes b -> Some (String.length b) | Link f | Copy f -> size f.src
  in
  if
    in_assets o.path
    && (match expected with Some n -> n >= 65536 | None -> false)
    && size prev = expected
  then link_or_copy prev f
  else
    match o.body with
    | Bytes b ->
        let n = String.length b in
        if n >= 65536 && size prev = Some n && Fs.read prev = Some b then link_or_copy prev f
        else write f b
    | Link src ->
        shipped ~linked:true src (fun () ->
            match expected with
            | Some n when n < 65536 -> copy src.src f
            | _ -> link_or_copy src.src f)
    | Copy src -> shipped src (fun () -> copy src.src f)

(* A targeted run keeps the rest of the site's output (6.3): every live file this run did not
   produce, linked from the live output. *)
let rest ~dir outputs =
  if not (Sys.file_exists dir) then []
  else
    let fresh = Hashtbl.create 64 in
    List.iter (fun (o : Build.output) -> Hashtbl.replace fresh o.path ()) outputs;
    List.filter_map
      (fun rel ->
        let top =
          match String.index_opt rel '/' with Some i -> String.sub rel 0 i | None -> rel
        in
        if Hashtbl.mem fresh rel || ours top then None
        else Some { Output.path = rel; body = Link (Output.file (Filename.concat dir rel)) })
      (Fs.files_under dir)

(* ── The spare: the previous output, updated in place ── *)

(* A compile in a project with a .lfm/ folder keeps the output it replaces there, as the spare, and
   builds the next output in it: only the files that changed are written, those no longer produced
   are removed, and the spare then takes the live output's place in one exchange, the replaced
   output becoming the spare. Nothing is deleted wholesale and nothing unchanged is written again.

   What the spare holds is known from a manifest written when it was last published: each file's
   content key and its size, modification time, inode and device as it was written. A file is kept
   only when its key is this run's and the file on disk is still exactly the one recorded; anything
   else (a file edited, replaced, added or removed since, by anyone) is written again or removed. *)

type record = { key : string; size : int; mtime : float; ino : int; dev : int }

(* What a file's content is, without reading a file this run did not write: bytes by their digest,
   a linked or copied file by its identity and state. *)
let key (o : Build.output) =
  (* A file by the stamp the compile took: the identity of what was checked. *)
  let file c (f : Output.file) =
    match f.stamp with Some st -> String.make 1 c ^ Fs.stamp_text st | None -> ""
  in
  match o.body with
  | Bytes b -> "B" ^ Digest.to_hex (Digest.string b)
  | Link f -> file 'L' f
  | Copy f -> file 'C' f

let recorded key f =
  match Unix.lstat f with
  | { st_kind = S_REG; st_size; st_mtime; st_ino; st_dev; _ } ->
      Some { key; size = st_size; mtime = st_mtime; ino = st_ino; dev = st_dev }
  | _ | (exception Unix.Unix_error _) -> None

let unchanged (r : record) f = match recorded r.key f with Some now -> now = r | None -> false

let manifest_read file =
  let t = Hashtbl.create 256 in
  (match Fs.read file with
  | None -> ()
  | Some text ->
      List.iter
        (fun line ->
          match String.split_on_char '\t' line with
          | [ path; key; size; mtime; ino; dev ] -> (
              match
                ( int_of_string_opt size,
                  float_of_string_opt mtime,
                  int_of_string_opt ino,
                  int_of_string_opt dev )
              with
              | Some size, Some mtime, Some ino, Some dev ->
                  Hashtbl.replace t path { key; size; mtime; ino; dev }
              | _ -> ())
          | _ -> ())
        (String.split_on_char '\n' text));
  t

(* A path that holds a tab or a line break is left out: its file is written again next time. *)
let manifest_write file records =
  let b = Buffer.create 16384 in
  List.iter
    (fun (path, r) ->
      if not (String.exists (fun c -> c = '\t' || c = '\n') path) then
        Printf.bprintf b "%s\t%s\t%d\t%h\t%d\t%d\n" path r.key r.size r.mtime r.ino r.dev)
    records;
  Fs.write_atomic file (Buffer.contents b)

(* Everything under [root] that neither is a wanted file nor leads to one goes, read from folder
   listings: a wanted name is checked file by file afterwards, and a name that leads to one but is
   no folder (a file, a symlink) is removed for the folder to be made. *)
let prune root ~wanted =
  let leads = Hashtbl.create 64 in
  Hashtbl.iter
    (fun path () ->
      let rec up p =
        let d = Filename.dirname p in
        if d <> "." && d <> p && not (Hashtbl.mem leads d) then (
          Hashtbl.replace leads d ();
          up d)
      in
      up path)
    wanted;
  let rec go rel =
    let at = if rel = "" then root else Filename.concat root rel in
    match Sys.readdir at with
    | names ->
        Array.iter
          (fun n ->
            let r = if rel = "" then n else Filename.concat rel n in
            if Hashtbl.mem wanted r then ()
            else if Hashtbl.mem leads r then
              (* Entered only as a real folder: a symlink there could lead out of the spare. *)
              match Unix.lstat (Filename.concat root r) with
              | { st_kind = S_DIR; _ } -> go r
              | _ | (exception Unix.Unix_error _) -> Fs.rm_rf (Filename.concat root r)
            else Fs.rm_rf (Filename.concat root r))
          names
    | exception Sys_error _ -> if rel <> "" then Fs.rm_rf at
  in
  go ""

(* The spare made to hold [outputs] exactly: what it lacks or holds differently written, what it
   holds beyond them removed. Answers each file's record as written. *)
let refresh ~par ~dir ~spare ~records outputs =
  let keys = Lfm_par.map ~light:true par key outputs in
  let wanted = Hashtbl.create 256 in
  List.iter (fun (o : Build.output) -> Hashtbl.replace wanted o.path ()) outputs;
  prune spare ~wanted;
  let made = Hashtbl.create 64 in
  List.iter
    (fun (o : Build.output) ->
      let d = Filename.dirname (Filename.concat spare o.path) in
      if not (Hashtbl.mem made d) then (
        Fs.mkdir_p d;
        Hashtbl.replace made d ()))
    outputs;
  Prof.stage "  writes" (fun () ->
      Lfm_par.map ~light:true par
        (fun ((o : Build.output), key) ->
          let f = Filename.concat spare o.path in
          match Hashtbl.find_opt records o.path with
          | Some r when r.key = key && key <> "" && unchanged r f -> (o.path, r)
          | _ -> (
              (* Never written over: the old file may be a link shared with the live output or the
                 image cache. *)
              Fs.rm_rf f;
              put ~dir ~into:spare o;
              ( o.path,
                match recorded key f with
                | Some r -> r
                | None -> { key = ""; size = -1; mtime = 0.; ino = 0; dev = 0 } )))
        (List.combine outputs keys))

let same_device a b =
  match (Unix.stat a, Unix.stat b) with
  | x, y -> x.st_dev = y.st_dev
  | exception Unix.Unix_error _ -> false

(* Without a spare: everything into a fresh folder beside the output, the replaced one deleted. *)
let run_fresh ~layout ~exchange ?rename ~par ~dir (outputs : Build.output list) =
  let next, old = places layout dir in
  match
    Prof.stage "  clear" (fun () ->
        recover layout ~dir ~old;
        Fs.rm_rf next;
        Fs.rm_rf old);
    Fs.mkdir_p next;
    let made = Hashtbl.create 16 in
    List.iter
      (fun (o : Build.output) ->
        let d = Filename.dirname (Filename.concat next o.path) in
        if not (Hashtbl.mem made d) then (
          Fs.mkdir_p d;
          Hashtbl.replace made d ()))
      outputs;
    (* Every file into the new folder, in parallel; the live output is not touched until the swap.
       A full run brings only what it references, so the rest drops out with the old output. *)
    Prof.stage "  writes" (fun () -> Lfm_par.iter ~light:true par (put ~dir ~into:next) outputs);
    swap ?rename ~exchange layout ~dir ~next ~old
  with
  | exception ((Sys_error _ | Unix.Unix_error _) as e) ->
      (* Nothing is published: the live output stays as it was. *)
      (try
         recover layout ~dir ~old;
         Fs.rm_rf next
       with Sys_error _ | Unix.Unix_error _ -> ());
      Error (message e)
  | dropped -> (
      (* The new output is live; the old one going is cleanup, and its failure only a warning. *)
      match Prof.stage "  drop old" (fun () -> rm_rf_par par dropped) with
      | () -> Ok []
      | exception ((Sys_error _ | Unix.Unix_error _) as e) ->
          Ok [ Printf.sprintf "The previous output stays at %s: %s." dropped (message e) ])

(* With a spare: it is brought to this run's output and exchanged with the live one. *)
let run_spare ~exchange ?rename ~par ~dir ~spare (outputs : Build.output list) =
  let live_manifest = spare ^ ".live" and spare_manifest = spare ^ ".spare" in
  let next, old = places Beside dir in
  match
    Prof.stage "  clear" (fun () ->
        recover Beside ~dir ~old;
        (* Left by a run without a spare. *)
        Fs.rm_rf next;
        Fs.rm_rf old);
    (match Unix.lstat spare with
    | { st_kind = S_DIR; _ } -> ()
    | _ -> Fs.rm_rf spare
    | exception Unix.Unix_error _ -> ());
    Fs.mkdir_p spare;
    let records = manifest_read spare_manifest and live = manifest_read live_manifest in
    let written = refresh ~par ~dir ~spare ~records outputs in
    let dropped = swap ?rename ~exchange Beside ~dir ~next:spare ~old in
    (written, live, dropped)
  with
  | exception ((Sys_error _ | Unix.Unix_error _) as e) ->
      (* Nothing is published: the live output stays as it was, the spare as far as it got (its
         manifest still says what it held, and what changed since is told by the files). *)
      (try recover Beside ~dir ~old with Sys_error _ | Unix.Unix_error _ -> ());
      Error (message e)
  | written, live, dropped -> (
      (* The replaced output becomes the spare: in place already after an exchange, moved there
         after two renames; a first publish leaves none. *)
      match
        if dropped <> spare && Sys.file_exists dropped then Sys.rename dropped spare;
        manifest_write live_manifest written;
        if Sys.file_exists spare then
          manifest_write spare_manifest (Hashtbl.fold (fun p r acc -> (p, r) :: acc) live [])
        else Fs.rm_rf spare_manifest
      with
      | () -> Ok []
      | exception ((Sys_error _ | Unix.Unix_error _) as e) ->
          (* The spare is written in full next time. *)
          (try Fs.rm_rf spare_manifest with Sys_error _ | Unix.Unix_error _ -> ());
          Ok [ Printf.sprintf "The previous output stays at %s: %s." dropped (message e) ])

(* [layout], [exchange] and [rename] are the machine's, except in tests, which force each path. *)
let run ?layout ?(exchange = Lfm_native.Files.exchange) ?rename ?(par = Lfm_par.sequential)
    ?(keep_rest = false) ?spare ~dir (outputs : Build.output list) =
  (* An output folder that is a symlink (to a deploy folder) is published where it points: the
     link stays, and nothing is ever deleted through it. A link to a folder not made yet gets that
     folder. *)
  let dir =
    match Unix.lstat dir with
    | { st_kind = S_LNK; _ } -> (
        let target () =
          let t = Unix.readlink dir in
          if Filename.is_relative t then Filename.concat (Filename.dirname dir) t else t
        in
        match Unix.realpath dir with
        | real -> real
        | exception Unix.Unix_error (Unix.ENOENT, _, _) -> (
            match
              Fs.mkdir_p (target ());
              Unix.realpath dir
            with
            | real -> real
            | exception (Unix.Unix_error _ | Sys_error _) -> dir)
        | exception Unix.Unix_error _ -> dir)
    | _ | (exception Unix.Unix_error _) -> dir
  in
  let layout =
    match layout with Some l -> l | None -> if mount_point dir then Inside else Beside
  in
  (* An interrupted run is put back first: the rest a targeted run keeps is read from the output. *)
  let recovered =
    match recover layout ~dir ~old:(snd (places layout dir)) with
    | () -> Ok ()
    | exception ((Sys_error _ | Unix.Unix_error _) as e) -> Error (message e)
  in
  match recovered with
  | Error e -> Error e
  | Ok () -> (
      let outputs = if keep_rest then outputs @ rest ~dir outputs else outputs in
      (* The spare serves only where it can be exchanged with the output: beside it, on its device. *)
      let spare =
        match (spare, layout) with
        | Some s, Beside -> (
            match Fs.mkdir_p (Filename.dirname s) with
            | () ->
                if
                  Sys.file_exists (Filename.dirname dir)
                  && same_device (Filename.dirname s) (Filename.dirname dir)
                then Some s
                else None
            | exception (Sys_error _ | Unix.Unix_error _) -> None)
        | _ -> None
      in
      match spare with
      | Some spare -> run_spare ~exchange ?rename ~par ~dir ~spare outputs
      | None -> run_fresh ~layout ~exchange ?rename ~par ~dir outputs)

type failure = Changed of string | Failed of string

let publish ?par ?keep_rest ?spare ~dir outputs =
  (* Every file taken from disk is still as the compile took it, before anything is touched. *)
  let changed (o : Build.output) =
    match o.body with
    | Bytes _ -> None
    | Copy f -> if Output.unchanged f then None else Some f.src
    | Link f -> if Output.unchanged ~linked:true f then None else Some f.src
  in
  match List.find_map changed outputs with
  | Some src -> Error (Changed src)
  | None -> Result.map_error (fun m -> Failed m) (run ?par ?keep_rest ?spare ~dir outputs)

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
  r = Ok []
  && tree dir = [ ("_assets/b.css", "b"); ("index.html", "two") ]
  && (not (Sys.file_exists (dir ^ ".next")))
  && not (Sys.file_exists (dir ^ ".old"))

let%test "a targeted publish keeps the rest of the output" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" in
  ignore (publish ~dir [ bytes "a/index.html" "a1"; bytes "b/index.html" "b1" ]);
  publish ~keep_rest:true ~dir [ bytes "a/index.html" "a2" ] = Ok []
  && tree dir = [ ("a/index.html", "a2"); ("b/index.html", "b1") ]

let%test "a run interrupted between its renames is put back before the next one" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" in
  ignore (publish ~dir [ bytes "index.html" "one"; bytes "_assets/a.css" "a" ]);
  (* Interrupted after the old output moved aside and before the new one moved in. *)
  Sys.rename dir (dir ^ ".old");
  Fs.write_atomic (Filename.concat (dir ^ ".next") "index.html") "half";
  publish ~keep_rest:true ~dir [ bytes "other.html" "x" ] = Ok []
  && tree dir = [ ("_assets/a.css", "a"); ("index.html", "one"); ("other.html", "x") ]

let%test "a failed publish leaves the live output as it was, its _assets/ included" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" in
  ignore (publish ~dir [ bytes "index.html" "one"; bytes "_assets/a.css" "a" ]);
  (* A file and a folder of the same name cannot both be written. *)
  let r = publish ~dir [ bytes "x" "file"; bytes "x/y" "under it"; bytes "_assets/b.css" "b" ] in
  Result.is_error r && tree dir = [ ("_assets/a.css", "a"); ("index.html", "one") ]

let%test "a symlinked output folder is published where it points; nothing is deleted through it" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let deploy = Filename.concat d "deploy" and dir = Filename.concat d "output" in
  Fs.write_atomic (Filename.concat deploy "keep.txt") "theirs";
  Unix.symlink deploy dir;
  publish ~dir [ bytes "index.html" "one" ] = Ok []
  && (Unix.lstat dir).st_kind = S_LNK
  && tree deploy = [ ("index.html", "one") ]

let%test "a symlinked output folder that does not exist yet is made where the link points" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" in
  Unix.symlink "deploy/site" dir;
  publish ~dir [ bytes "index.html" "one" ] = Ok []
  && (Unix.lstat dir).st_kind = S_LNK
  && tree (Filename.concat d "deploy/site") = [ ("index.html", "one") ]

let%test "an asset whose size differs from what this run expects is written again" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" in
  ignore (publish ~dir [ bytes "_assets/a.css" "whole" ]);
  (* A truncated file left by something else under the same name. *)
  Unix.chmod (Filename.concat dir "_assets/a.css") 0o644;
  Out_channel.with_open_bin (Filename.concat dir "_assets/a.css") (fun oc -> output_string oc "wh");
  publish ~dir [ bytes "_assets/a.css" "whole" ] = Ok []
  && tree dir = [ ("_assets/a.css", "whole") ]

let%test "the live output keeps its assets while the new one is written" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" in
  ignore (publish ~dir [ bytes "_assets/a.css" "a"; bytes "index.html" "one" ]);
  (* The probe copies from the live _assets/ while the new output is written: it must be there. *)
  let probe =
    { Output.path = "probe"; body = Copy (Output.file (Filename.concat dir "_assets/a.css")) }
  in
  publish ~dir [ bytes "_assets/a.css" "a"; probe ] = Ok []
  && tree dir = [ ("_assets/a.css", "a"); ("probe", "a") ]

let%test "inside a mount point, entries swap one level down; the folder itself stays" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" in
  ignore (run ~layout:Inside ~dir [ bytes "index.html" "one"; bytes "a/b.html" "b" ]);
  let ino = (Unix.stat dir).st_ino in
  run ~layout:Inside ~dir [ bytes "index.html" "two" ] = Ok []
  && tree dir = [ ("index.html", "two") ]
  && (Unix.stat dir).st_ino = ino
  && run ~layout:Inside ~keep_rest:true ~dir [ bytes "c.html" "c" ] = Ok []
  && tree dir = [ ("c.html", "c"); ("index.html", "two") ]

let%test "without an atomic exchange, two renames publish just the same" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" in
  let exchange _ _ = Error "not here" in
  ignore (run ~exchange ~dir [ bytes "index.html" "one" ]);
  run ~exchange ~dir [ bytes "index.html" "two" ] = Ok []
  && tree dir = [ ("index.html", "two") ]
  && not (Sys.file_exists (dir ^ ".old"))

let%test "a bind mount on the same device is a mount point: mountinfo lists it" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "my out" in
  Fs.mkdir_p dir;
  let real = Unix.realpath dir in
  let escaped = String.concat "\\040" (String.split_on_char ' ' real) in
  let info = Filename.concat d "mountinfo" in
  Fs.write_atomic info
    (Printf.sprintf
       "22 1 0:21 / / rw shared:1 - ext4 /dev/a rw\n36 22 0:21 /src %s rw - ext4 /dev/a rw\n"
       escaped);
  mounts_of "1 2 3 / /a\\040b rw" = [ "/a b" ]
  && mount_point ~mountinfo:info dir
  && (not (mount_point ~mountinfo:info d))
  && not (mount_point ~mountinfo:(Filename.concat d "none") dir)

let%test "inside a mount point, a run stopped midway is put back before the next one" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" in
  ignore (run ~layout:Inside ~dir [ bytes "index.html" "one"; bytes "a.html" "a" ]);
  (* Stopped after moving index.html out and before moving the new entries in. *)
  let next, old = places Inside dir in
  Fs.mkdir_p old;
  Sys.rename (Filename.concat dir "index.html") (Filename.concat old "index.html");
  Fs.write_atomic (Filename.concat next "half.html") "half";
  run ~layout:Inside ~keep_rest:true ~dir [ bytes "b.html" "b" ] = Ok []
  && tree dir = [ ("a.html", "a"); ("b.html", "b"); ("index.html", "one") ]

let%test "a two-rename swap whose second rename fails puts the live output back" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" in
  ignore (publish ~dir [ bytes "index.html" "one" ]);
  let next, old = places Beside dir in
  (* No new output where it should be: the rename into place fails. *)
  match swap ~exchange:(fun _ _ -> Error "no") Beside ~dir ~next ~old with
  | _ -> false
  | exception Sys_error _ -> tree dir = [ ("index.html", "one") ] && not (Sys.file_exists old)

let%test "inside a mount point, a swap that fails midway leaves the old output whole" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" in
  ignore (run ~layout:Inside ~dir [ bytes "a.html" "a1"; bytes "b.html" "b1" ]);
  (* The second entry moved into place fails, as a busy nested mount would. *)
  let n = ref 0 in
  let rename a b =
    incr n;
    if !n = 2 then raise (Sys_error "busy") else Sys.rename a b
  in
  Result.is_error (run ~layout:Inside ~rename ~dir [ bytes "a.html" "a2"; bytes "b.html" "b2" ])
  && tree dir = [ ("a.html", "a1"); ("b.html", "b1") ]

(* ── The spare ── *)

let%fixture ino f = (Unix.lstat f).st_ino

let%test "with a spare, a publish writes only what changed and deletes nothing wholesale" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" and spare = Filename.concat d ".lfm/output" in
  let pub l = publish ~spare ~dir l = Ok [] in
  let site v =
    [ bytes "index.html" ("home" ^ v); bytes "a/index.html" "a"; bytes "_assets/s.css" "s" ]
  in
  pub (site "1")
  && pub (site "1")
  &&
  (* The spare holds the first output now; a third publish brings it to the new one. *)
  let a = ino (Filename.concat spare "a/index.html") in
  pub (site "2")
  && tree dir = [ ("_assets/s.css", "s"); ("a/index.html", "a"); ("index.html", "home2") ]
  && ino (Filename.concat dir "a/index.html") = a
  && tree spare = [ ("_assets/s.css", "s"); ("a/index.html", "a"); ("index.html", "home1") ]
  && (not (Sys.file_exists (dir ^ ".next")))
  && not (Sys.file_exists (dir ^ ".old"))

let%test "with a spare, files edited, added or removed by anything else are put right" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" and spare = Filename.concat d ".lfm/output" in
  let site = [ bytes "index.html" "home"; bytes "a/b.html" "b"; bytes "c.html" "c" ] in
  ignore (publish ~spare ~dir site);
  ignore (publish ~spare ~dir site);
  (* The spare, edited in place keeping its size, one file gone, one added, a folder where a file
     was; the live output edited too. *)
  Fs.write_atomic (Filename.concat spare "index.html") "HOME";
  Sys.remove (Filename.concat spare "c.html");
  Fs.write_atomic (Filename.concat spare "extra.html") "x";
  Fs.rm_rf (Filename.concat spare "a");
  Fs.write_atomic (Filename.concat spare "a") "file";
  Fs.write_atomic (Filename.concat dir "c.html") "C";
  publish ~spare ~dir site = Ok []
  && tree dir = [ ("a/b.html", "b"); ("c.html", "c"); ("index.html", "home") ]
  && publish ~spare ~dir site = Ok []
  && tree dir = [ ("a/b.html", "b"); ("c.html", "c"); ("index.html", "home") ]
  && publish ~spare ~dir [ bytes "a" "now a file"; bytes "index.html" "home" ] = Ok []
  && tree dir = [ ("a", "now a file"); ("index.html", "home") ]

let%test "a file written after the compile took it is not shipped: the live output stays" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" and src = Filename.concat d "robots.txt" in
  Fs.write_atomic src "User-agent: *";
  ignore
    (publish ~dir
       [ bytes "index.html" "one"; { Output.path = "robots.txt"; body = Copy (Output.file src) } ]);
  let taken = { Output.path = "robots.txt"; body = Copy (Output.file src) } in
  (* An agent's edit lands after the checks read the file, before publish copies it. *)
  Unix.sleepf 0.01;
  Fs.write_atomic src "User-agent: *\nDisallow: /";
  match publish ~dir [ bytes "index.html" "two"; taken ] with
  | Error (Changed f) ->
      f = src && tree dir = [ ("index.html", "one"); ("robots.txt", "User-agent: *") ]
  | Error (Failed _) | Ok _ -> false

let%test "with a spare, a cached file is kept while it is the same, brought again when not" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" and spare = Filename.concat d ".lfm/output" in
  let small = Filename.concat d "small.png" and large = Filename.concat d "large.png" in
  Fs.write_atomic small "png1";
  Fs.write_atomic large (String.make 70_000 'x');
  (* Each compile stamps the files it takes. *)
  let site () =
    [
      { Output.path = "_assets/s.png"; body = Link (Output.file small) };
      { Output.path = "_assets/l.png"; body = Link (Output.file large) };
    ]
  in
  ignore (publish ~spare ~dir (site ()));
  ignore (publish ~spare ~dir (site ()));
  let kept = ino (Filename.concat spare "_assets/s.png") in
  publish ~spare ~dir (site ()) = Ok []
  (* A small file is copied, a large one linked; an unchanged one is not brought again. *)
  && ino (Filename.concat dir "_assets/s.png") = kept
  && ino (Filename.concat dir "_assets/s.png") <> ino small
  && ino (Filename.concat dir "_assets/l.png") = ino large
  && (Fs.write_atomic small "png2";
      publish ~spare ~dir (site ()) = Ok [])
  && Fs.read (Filename.concat dir "_assets/s.png") = Some "png2"

let%test "with a spare and no atomic exchange, two renames publish and keep the spare" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" and spare = Filename.concat d ".lfm/output" in
  let exchange _ _ = Error "not here" in
  ignore (run ~exchange ~spare ~dir [ bytes "index.html" "one" ]);
  run ~exchange ~spare ~dir [ bytes "index.html" "two" ] = Ok []
  && run ~exchange ~spare ~dir [ bytes "index.html" "three" ] = Ok []
  && tree dir = [ ("index.html", "three") ]
  && tree spare = [ ("index.html", "two") ]
  && not (Sys.file_exists (dir ^ ".old"))

let%test "with a spare, a targeted publish keeps the rest and a failed one changes nothing live" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" and spare = Filename.concat d ".lfm/output" in
  ignore (publish ~spare ~dir [ bytes "a/index.html" "a1"; bytes "b/index.html" "b1" ]);
  ignore (publish ~spare ~dir [ bytes "a/index.html" "a1"; bytes "b/index.html" "b1" ]);
  publish ~spare ~keep_rest:true ~dir [ bytes "a/index.html" "a2" ] = Ok []
  && tree dir = [ ("a/index.html", "a2"); ("b/index.html", "b1") ]
  && Result.is_error (publish ~spare ~dir [ bytes "x" "file"; bytes "x/y" "under it" ])
  && tree dir = [ ("a/index.html", "a2"); ("b/index.html", "b1") ]
  && publish ~spare ~dir [ bytes "a/index.html" "a3" ] = Ok []
  && tree dir = [ ("a/index.html", "a3") ]

let%test "with a spare, a symlink put in the output is removed, never followed" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" and spare = Filename.concat d ".lfm/output" in
  let theirs = Filename.concat d "theirs" in
  Fs.write_atomic (Filename.concat theirs "keep.txt") "mine";
  let site = [ bytes "a/index.html" "a"; bytes "b.html" "b" ] in
  ignore (publish ~spare ~dir site);
  ignore (publish ~spare ~dir site);
  (* Links in the spare where a folder and a file are wanted. *)
  Fs.rm_rf (Filename.concat spare "a");
  Unix.symlink theirs (Filename.concat spare "a");
  Sys.remove (Filename.concat spare "b.html");
  Unix.symlink (Filename.concat theirs "keep.txt") (Filename.concat spare "b.html");
  publish ~spare ~dir site = Ok []
  && tree dir = [ ("a/index.html", "a"); ("b.html", "b") ]
  && tree theirs = [ ("keep.txt", "mine") ]
  && (Unix.lstat (Filename.concat dir "a")).st_kind = S_DIR

let%test "inside a mount point the spare is not used" =
  Lfm_testkit.with_temp_dir "lfm-pub" @@ fun d ->
  let dir = Filename.concat d "output" and spare = Filename.concat d ".lfm/output" in
  ignore (run ~layout:Inside ~spare ~dir [ bytes "index.html" "one" ]);
  run ~layout:Inside ~spare ~dir [ bytes "index.html" "two" ] = Ok []
  && tree dir = [ ("index.html", "two") ]
  && not (Sys.file_exists spare)
