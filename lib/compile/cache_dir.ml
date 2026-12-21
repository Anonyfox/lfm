open Lfm_base

(* A folder of lfm's own files, each named by a 32-digit hex digest and one suffix, kept for one
   compile's generation: what the compile used stays, the rest is swept after it. Only regular,
   digest-named files present at the start are candidates. Never follow a redirected cache or sweep
   a replacement folder. *)
let identity kind path =
  match Fs.lstat path with
  | s when s.st_kind = kind -> Some (s.st_dev, s.st_ino)
  | _ | (exception Unix.Unix_error _) -> None

let directory dir =
  Option.bind (identity Unix.S_DIR (Filename.dirname dir)) (fun _ -> identity Unix.S_DIR dir)

let owned ~suffix name =
  String.length name = 32 + String.length suffix
  && Filename.check_suffix name suffix
  && String.for_all (function '0' .. '9' | 'a' .. 'f' -> true | _ -> false) (String.sub name 0 32)

type t = {
  dir : string;
  suffix : string;
  before : (int * int) option;
  files : (string * (int * int)) list;
  used : (string, unit) Hashtbl.t;
  guard : Mutex.t;
  mutable unnamed : bool;
}

let scan ~suffix dir =
  let before = directory dir in
  let files =
    match before with
    | None -> []
    | Some _ ->
        Fs.observing_with None (fun () -> Fs.entries dir)
        |> List.filter_map (fun name ->
            if not (owned ~suffix name) then None
            else Option.map (fun id -> (name, id)) (identity Unix.S_REG (Filename.concat dir name)))
  in
  { dir; suffix; before; files; used = Hashtbl.create 64; guard = Mutex.create (); unnamed = false }

let dir t = t.dir
let name t key = key ^ t.suffix
let use t name = Mutex.protect t.guard (fun () -> Hashtbl.replace t.used name ())
let unnamed t = Mutex.protect t.guard (fun () -> t.unnamed <- true)

(* A file that cannot be read is a miss, one that cannot be written is made again next time. *)
let load t name =
  try Fs.read (Filename.concat t.dir name) with Sys_error _ | Unix.Unix_error _ -> None

let store t name bytes =
  try Fs.write_atomic (Filename.concat t.dir name) bytes
  with Sys_error _ | Unix.Unix_error _ -> ()

let sweep t =
  if (not t.unnamed) && t.before <> None && directory t.dir = t.before then
    List.iter
      (fun (name, id) ->
        let path = Filename.concat t.dir name in
        if (not (Hashtbl.mem t.used name)) && identity Unix.S_REG path = Some id then
          try Fs.unlink path with Sys_error _ -> ())
      t.files
