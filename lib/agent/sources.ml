(* The digest of a project's sources (section 8): every file under its folder that a compile can
   read, by path and content. Files are hashed only when their size, modification time or inode
   changed since the stamps last recorded them, so an unchanged site costs one stat per file. *)
open Lfm_base

(* Not sources: lfm's output, its distribution and cache, version control and anything hidden,
   installed packages. *)
let skipped project =
  let out = Lfm_compile.Build.output_dir project in
  let root = State.root project in
  let outs = [ out; out ^ ".next"; out ^ ".old"; Filename.concat root "distribution"; Filename.concat root "_distribution" ] in
  fun rel ->
    let name = Filename.basename rel in
    (name <> "" && name.[0] = '.')
    || name = "node_modules"
    || List.mem (Filename.concat root rel) outs
[@@ocamlformat "disable"]

type stamp = { size : int; mtime : float; ino : int; hash : string }

let read_stamps file =
  let t = Hashtbl.create 512 in
  (match Fs.read file with
  | None -> ()
  | Some text ->
      List.iter
        (fun line ->
          match String.split_on_char '\t' line with
          | [ path; size; mtime; ino; hash ] -> (
              match (int_of_string_opt size, float_of_string_opt mtime, int_of_string_opt ino) with
              | Some size, Some mtime, Some ino -> Hashtbl.replace t path { size; mtime; ino; hash }
              | _ -> ())
          | _ -> ())
        (String.split_on_char '\n' text));
  t

let write_stamps file stamps =
  let b = Buffer.create 16384 in
  List.iter
    (fun (path, s) -> Printf.bprintf b "%s\t%d\t%h\t%d\t%s\n" path s.size s.mtime s.ino s.hash)
    stamps;
  Fs.write_atomic file (Buffer.contents b)

(* The digest, and the files read: [(relative path, stamp)] in path order. *)
let scan project =
  let root = State.root project in
  let skip = skipped project in
  let file = State.file root "sources" in
  let old = read_stamps file in
  let paths =
    List.sort compare
      (Fs.files_under ~follow:true ~enter:(fun rel -> not (skip rel)) root
      |> List.filter (fun rel -> not (skip rel)))
  in
  let stamps =
    List.filter_map
      (fun rel ->
        let abs = Filename.concat root rel in
        match Unix.stat abs with
        | { st_kind = S_REG; st_size; st_mtime; st_ino; _ } -> (
            match Hashtbl.find_opt old rel with
            | Some s when s.size = st_size && s.mtime = st_mtime && s.ino = st_ino -> Some (rel, s)
            | _ -> (
                match Digest.file abs with
                | h -> Some (rel, { size = st_size; mtime = st_mtime; ino = st_ino; hash = Digest.to_hex h })
                | exception Sys_error _ -> None))
        | _ | (exception Unix.Unix_error _) -> None)
      paths
  in
  let changed =
    Hashtbl.length old <> List.length stamps
    || List.exists (fun (rel, s) -> Hashtbl.find_opt old rel <> Some s) stamps
  in
  if changed then (try write_stamps file stamps with Sys_error _ | Unix.Unix_error _ -> ());
  let b = Buffer.create (List.length stamps * 48) in
  List.iter (fun (rel, s) -> Printf.bprintf b "%s\000%s\n" rel s.hash) stamps;
  (Digest.to_hex (Digest.string (Buffer.contents b)), stamps)
[@@ocamlformat "disable"]

let digest project = fst (scan project)
