(* The digest of a project's sources (section 8): every file under its folder that a compile can
   read, by path and content. Files are hashed only when their size, modification time or inode
   changed since the stamps last recorded them, so an unchanged site costs one stat per file. *)
open Lfm_base

(* Public trees follow the publisher's rules even for hidden names. Remember each directory as
   we enter it so checking membership never scans the list of pages for each source. *)
let filters project =
  let root = State.root project in
  let real_root = lazy (Fs.realpath root) in
  let public = Hashtbl.create 16 in
  List.iter
    (fun (dir, _) -> Hashtbl.replace public dir ())
    (Lfm_compile.Build.public_folders project);
  let inside path =
    try Fs.is_under ~dir:(Lazy.force real_root) (Fs.realpath path) with Unix.Unix_error _ -> false
  in
  let out = Lfm_compile.Build.output_dir project in
  let outs =
    [
      out;
      out ^ ".next";
      out ^ ".old";
      Filename.concat root "distribution";
      Filename.concat root "_distribution";
    ]
  in
  let ordinary path name =
    not
      (String.starts_with ~prefix:"." name
      || Fs.temporary name || name = "node_modules" || List.mem path outs)
  in
  let enter rel =
    let path = Filename.concat root rel in
    if Hashtbl.mem public path || Hashtbl.mem public (Filename.dirname path) then (
      Hashtbl.replace public path ();
      inside path)
    else ordinary path (Filename.basename rel)
  in
  let include_file rel =
    let path = Filename.concat root rel in
    let name = Filename.basename rel in
    if Hashtbl.mem public (Filename.dirname path) then Lfm_compile.Public.ships name && inside path
    else ordinary path name
  in
  (enter, include_file)

(* What the stamps file remembers of a file: its stamp as text and its content's hash. *)
type known = { stamp : string; hash : string }

let read_stamps file =
  let t = Hashtbl.create 512 in
  (match Fs.read file with
  | None -> ()
  | Some text ->
      List.iter
        (fun line ->
          match String.split_on_char '\t' line with
          | [ path; stamp; hash ] -> Hashtbl.replace t path { stamp; hash }
          | _ -> ())
        (String.split_on_char '\n' text));
  t

let write_stamps file stamps =
  let b = Buffer.create 16384 in
  List.iter (fun (path, k) -> Printf.bprintf b "%s\t%s\t%s\n" path k.stamp k.hash) stamps;
  Fs.write_atomic file (Buffer.contents b)

(* The digest, and the files read: [(relative path, stamp)] in path order. *)
let scan ?visit project =
  (* Empty folders matter too: a new component without a template is a finding. *)
  let dirs = ref [] in
  let visit path entries =
    dirs := path :: !dirs;
    Option.iter (fun f -> f path entries) visit
  in
  let root = State.root project in
  let enter, include_file = filters project in
  let file = State.file root "sources" in
  let old = read_stamps file in
  let now = Unix.gettimeofday () in
  (* Each file with its hash, and whether the hash may be remembered: a file changed in the last
     seconds may change again under the same stamp, so it is hashed again next time. The walk
     states each file once; its stamp is the one the stamps file compares. *)
  let read =
    List.filter_map
      (fun (rel, (e : Fs.entry)) ->
        if e.kind <> Fs.File || not (include_file rel) then None
        else
          let stamp = Fs.stamp_text e.stamp in
          match Hashtbl.find_opt old rel with
          | Some k when k.stamp = stamp -> Some (rel, k, true)
          | _ -> (
              match Digest.file (Filename.concat root rel) with
              | h -> Some (rel, { stamp; hash = Digest.to_hex h }, Fs.settled ~now e.stamp)
              | exception Sys_error _ -> None))
      (Fs.walk ~visit ~follow:true ~enter root)
  in
  let stamps = List.map (fun (rel, k, _) -> (rel, k)) read in
  let kept = List.filter_map (fun (rel, k, keep) -> if keep then Some (rel, k) else None) read in
  let changed =
    Hashtbl.length old <> List.length kept
    || List.exists (fun (rel, k) -> Hashtbl.find_opt old rel <> Some k) kept
  in
  (if changed then try write_stamps file kept with Sys_error _ | Unix.Unix_error _ -> ());
  let b = Buffer.create (List.length stamps * 48) in
  Buffer.add_string b (Lfm_compile.Build.ambient (Lfm_research.Day.today ()));
  List.sort compare !dirs |> List.iter (fun d -> Printf.bprintf b "%s/\000" d);
  List.iter (fun (rel, s) -> Printf.bprintf b "%s\000%s\n" rel s.hash) stamps;
  (Digest.to_hex (Digest.string (Buffer.contents b)), stamps)

let digest project = fst (scan project)

let snapshot project =
  let t = Snapshot.create (State.root project) in
  let digest = fst (scan ~visit:(Snapshot.visit t) project) in
  Stage.snapshot t;
  digest
