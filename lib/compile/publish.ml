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

(* Everything under _assets/ is named by its content: the same name and size is the same file. *)
let assets = "_assets"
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

(* [layout], [exchange] and [rename] are the machine's, except in tests, which force each path. *)
let run ?layout ?(exchange = Fs.exchange) ?rename ?(par = Lfm_par.sequential) ?(keep_rest = false)
    ~dir (outputs : Build.output list) =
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
  let next, old = places layout dir in
  match
    Prof.stage "  clear" (fun () ->
        recover layout ~dir ~old;
        Fs.rm_rf next;
        Fs.rm_rf old);
    Fs.mkdir_p next;
    let made = Hashtbl.create 16 in
    let ensure d =
      if not (Hashtbl.mem made d) then (
        Fs.mkdir_p d;
        Hashtbl.replace made d ())
    in
    (* A targeted run keeps the rest of the site's output (6.3), linked from the live one. *)
    if keep_rest && Sys.file_exists dir then (
      let fresh = Hashtbl.create 64 in
      List.iter (fun (o : Build.output) -> Hashtbl.replace fresh o.path ()) outputs;
      List.iter
        (fun rel ->
          if not (Hashtbl.mem fresh rel) then (
            let dst = Filename.concat next rel in
            ensure (Filename.dirname dst);
            link_or_copy (Filename.concat dir rel) dst))
        (List.filter
           (fun rel ->
             match String.index_opt rel '/' with
             | Some i -> not (ours (String.sub rel 0 i))
             | None -> not (ours rel))
           (Fs.files_under dir)));
    List.iter
      (fun (o : Build.output) -> ensure (Filename.dirname (Filename.concat next o.path)))
      outputs;
    (* Every file into the new folder, in parallel; the live output is not touched until the swap.
       A large file the live output already has is linked from there, not written again (C3): an
       asset at the size this run expects (its name is its content), any other with the same bytes.
       Small files are cheaper to write than to link (measured: a 150-page site's writes take 15 ms
       written, 45 ms linked). A full run brings only what it references, so the rest drops out with
       the old output. *)
    Prof.stage "  writes" (fun () ->
        Lfm_par.iter par
          (fun (o : Build.output) ->
            let f = Filename.concat next o.path and prev = Filename.concat dir o.path in
            let expected =
              match o.body with
              | Bytes b -> Some (String.length b)
              | Link src | Copy src -> size src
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
                  if n >= 65536 && size prev = Some n && Fs.read prev = Some b then
                    link_or_copy prev f
                  else write f b
              | Link src -> link_or_copy src f
              | Copy src -> copy src f)
          outputs);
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

let publish ?par ?keep_rest ~dir outputs = run ?par ?keep_rest ~dir outputs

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
  let probe = { Output.path = "probe"; body = Copy (Filename.concat dir "_assets/a.css") } in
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
