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
let scan project =
  let root = State.root project in
  let skip = skipped project in
  let file = State.file root "sources" in
  let old = read_stamps file in
  let now = Unix.gettimeofday () in
  let paths =
    List.sort compare
      (Fs.files_under ~follow:true ~enter:(fun rel -> not (skip rel)) root
      |> List.filter (fun rel -> not (skip rel)))
  in
  (* Each file with its hash, and whether the hash may be remembered: a file changed in the last
     seconds may change again under the same stamp, so it is hashed again next time. *)
  let read =
    List.filter_map
      (fun rel ->
        let abs = Filename.concat root rel in
        match Unix.stat abs with
        | { st_kind = S_REG; _ } as stats -> (
            let st = Fs.stamp_of_stats stats in
            let stamp = Fs.stamp_text st in
            match Hashtbl.find_opt old rel with
            | Some k when k.stamp = stamp -> Some (rel, k, true)
            | _ -> (
                match Digest.file abs with
                | h -> Some (rel, { stamp; hash = Digest.to_hex h }, Fs.settled ~now st)
                | exception Sys_error _ -> None))
        | _ | (exception Unix.Unix_error _) -> None)
      paths
  in
  let stamps = List.map (fun (rel, k, _) -> (rel, k)) read in
  let kept = List.filter_map (fun (rel, k, keep) -> if keep then Some (rel, k) else None) read in
  let changed =
    Hashtbl.length old <> List.length kept
    || List.exists (fun (rel, k) -> Hashtbl.find_opt old rel <> Some k) kept
  in
  if changed then (try write_stamps file kept with Sys_error _ | Unix.Unix_error _ -> ());
  let b = Buffer.create (List.length stamps * 48) in
  List.iter (fun (rel, s) -> Printf.bprintf b "%s\000%s\n" rel s.hash) stamps;
  (Digest.to_hex (Digest.string (Buffer.contents b)), stamps)
[@@ocamlformat "disable"]

let digest project = fst (scan project)
