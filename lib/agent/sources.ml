(* The digest of a project's sources (section 8), by path and content.
   Reuse a settled file's hash only on a full stamp match. *)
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

(* A stamp already names the underlying file by device and inode. Paths
   still enter the source digest in full, even for aliases. Keep all five
   fields losslessly. In inode order, successive times and inode numbers
   often differ by just a few bits. Group the deltas by field so repeated
   hashes and the high zero bytes compress well. *)
let record = (5 * 8) + 16
let version = "S1"

let encode table =
  let rows = Hashtbl.to_seq table |> Array.of_seq in
  Array.sort
    (fun ((a : Fs.stamp), _) ((b : Fs.stamp), _) -> compare (a.dev, a.ino) (b.dev, b.ino))
    rows;
  let n = Array.length rows in
  let bytes = Bytes.create (record * n) in
  let column k value =
    let prev = ref 0L in
    Array.iteri
      (fun i (stamp, _) ->
        let x = value stamp in
        Bytes.set_int64_le bytes (8 * ((k * n) + i)) (Int64.sub x !prev);
        prev := x)
      rows
  in
  column 0 (fun s -> Int64.of_int s.dev);
  column 1 (fun s -> Int64.of_int s.ino);
  column 2 (fun s -> Int64.of_int s.size);
  column 3 (fun s -> Int64.bits_of_float s.mtime);
  column 4 (fun s -> Int64.bits_of_float s.ctime);
  Array.iteri (fun i (_, hash) -> Bytes.blit_string hash 0 bytes ((40 * n) + (16 * i)) 16) rows;
  Bytes.unsafe_to_string bytes

let decode data =
  let n = String.length data / record in
  let table = Hashtbl.create n in
  let column k =
    let prev = ref 0L in
    fun i ->
      prev := Int64.add !prev (String.get_int64_le data (8 * ((k * n) + i)));
      !prev
  in
  let dev = column 0
  and ino = column 1
  and size = column 2
  and mtime = column 3
  and ctime = column 4 in
  for i = 0 to n - 1 do
    let stamp =
      {
        Fs.dev = Int64.to_int (dev i);
        ino = Int64.to_int (ino i);
        size = Int64.to_int (size i);
        mtime = Int64.float_of_bits (mtime i);
        ctime = Int64.float_of_bits (ctime i);
      }
    in
    Hashtbl.replace table stamp (String.sub data ((40 * n) + (16 * i)) 16)
  done;
  table

(* Hashing this many bytes takes longer (about 6 ms) than starting the pool's domains. *)
let worth_domains = 4 lsl 20

(* Relative paths and content hashes in path order. *)
let scan ?visit ?(par = Lfm_par.sequential) project =
  (* Empty folders matter too: a new component without a template is a finding. *)
  let dirs = ref [] in
  let visit path entries =
    dirs := path :: !dirs;
    Option.iter (fun f -> f path entries) visit
  in
  let root = State.root project in
  let enter, include_file = filters project in
  let file = State.file root "sources" in
  let saved = State.load file version in
  let old =
    match saved with
    | Some data when String.length data mod record = 0 -> decode data
    | _ -> Hashtbl.create 512
  in
  let kept = Hashtbl.create (Hashtbl.length old)
  and changed = ref (saved = None && Fs.exists file) in
  let now = Unix.gettimeofday () in
  (* The walk states each file once; its stamp is the one the stamps file compares. *)
  let files =
    List.filter_map
      (fun (rel, (e : Fs.entry)) ->
        if e.kind <> Fs.File || not (include_file rel) then None
        else Some (rel, e.stamp, Hashtbl.find_opt old e.stamp))
      (Fs.walk ~visit ~follow:true ~enter root)
  in
  let unread =
    List.fold_left
      (fun n (_, (s : Fs.stamp), hash) -> if hash = None then n + s.size else n)
      0 files
  in
  let hashed =
    Lfm_par.map par ~light:(unread < worth_domains)
      (fun (rel, stamp, hash) ->
        match hash with
        | Some _ -> (rel, stamp, hash)
        | None -> (
            match Fs.digest ~stamp (Filename.concat root rel) with
            | hash -> (rel, stamp, Some hash)
            | exception Sys_error _ -> (rel, stamp, None)))
      files
  in
  let stamps =
    List.filter_map
      (fun (rel, stamp, hash) ->
        Option.map
          (fun hash ->
            (* A file changed in the last seconds may change again under the same stamp: its hash is
               used, and taken again next time. *)
            if Hashtbl.mem old stamp then Hashtbl.replace kept stamp hash
            else if Fs.settled ~now stamp then (
              changed := true;
              Hashtbl.replace kept stamp hash);
            (rel, hash))
          hash)
      hashed
  in
  if !changed || Hashtbl.length kept <> Hashtbl.length old then
    State.save root file version (encode kept);
  let b = Buffer.create (List.length stamps * 48) in
  Buffer.add_string b (Lfm_compile.Build.ambient (Lfm_base.Day.today ()));
  List.sort compare !dirs |> List.iter (fun d -> Printf.bprintf b "%s/\000" d);
  List.iter (fun (rel, s) -> Printf.bprintf b "%s\000%s\n" rel (Digest.to_hex s)) stamps;
  (Digest.to_hex (Digest.string (Buffer.contents b)), stamps)

let digest ?par project = fst (scan ?par project)

let snapshot ?par project =
  let t = Snapshot.create (State.root project) in
  let digest = fst (scan ~visit:(Snapshot.visit t) ?par project) in
  Stage.snapshot t;
  digest

let%test "the binary stamp table keeps exact time bits, device, inode, size and digest" =
  let table = Hashtbl.create 3 in
  let a = { Fs.size = 42; mtime = 1.0000000000000002; ctime = 2.5; dev = 1; ino = max_int } in
  let stamps = [ a; { a with dev = 2; mtime = 1. }; { a with size = 0; ino = 1; ctime = -1. } ] in
  List.iter (fun s -> Hashtbl.add table s (Digest.string (Fs.stamp_text s))) stamps;
  let back = decode (encode table) in
  List.for_all (fun s -> Hashtbl.find_opt back s = Some (Hashtbl.find table s)) stamps
