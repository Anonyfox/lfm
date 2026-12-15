(* A scoped filesystem, shared only by the workers inheriting this
   scope. Atomic replacements install fresh identities. No disk fallback,
   even for a missing lookup. *)
type node = { metadata : Unix.stats; data : string option }
type t = { nodes : (string, node) Hashtbl.t; guard : Mutex.t }

let serial = Atomic.make 1
let fresh () = Atomic.fetch_and_add serial 1

(* Every replacement allocates its inode under the tree lock. Taking the
   boundary under that same lock orders it with publication of the node. *)
let next_inode t = Mutex.protect t.guard (fun () -> Atomic.get serial)

let node ~readonly data =
  let ino = fresh () and dir = Option.is_none data in
  let now = Unix.gettimeofday () in
  let metadata : Unix.stats =
    {
      st_dev = -1;
      st_ino = ino;
      st_kind = (if dir then S_DIR else S_REG);
      st_perm = (if dir then 0o755 else if readonly then 0o444 else 0o644);
      st_nlink = 1;
      st_uid = 0;
      st_gid = 0;
      st_rdev = 0;
      st_size = Option.fold ~none:0 ~some:String.length data;
      st_atime = now;
      st_mtime = now;
      st_ctime = now;
    }
  in
  { metadata; data }

let create () =
  let nodes = Hashtbl.create 32 in
  Hashtbl.add nodes "/" (node ~readonly:false None);
  { nodes; guard = Mutex.create () }

let find t path =
  match Hashtbl.find_opt t.nodes path with
  | Some n -> n
  | None -> raise (Unix.Unix_error (ENOENT, "stat", path))

let stat t path = Mutex.protect t.guard (fun () -> (find t path).metadata)

let read t path =
  Mutex.protect t.guard @@ fun () ->
  match Hashtbl.find_opt t.nodes path with
  | Some { metadata; data = Some bytes } -> (metadata, bytes)
  | Some _ -> raise (Sys_error (path ^ ": Is a directory"))
  | None -> raise (Sys_error (path ^ ": No such file or directory"))

let rec ensure t dir =
  match Hashtbl.find_opt t.nodes dir with
  | Some { data = None; _ } -> ()
  | Some _ -> raise (Sys_error (dir ^ ": Not a directory"))
  | None ->
      if dir <> "/" then ensure t (Filename.dirname dir);
      Hashtbl.add t.nodes dir (node ~readonly:false None)

let mkdir t path = Mutex.protect t.guard (fun () -> ensure t path)

let write t ~readonly path data =
  Mutex.protect t.guard @@ fun () ->
  ensure t (Filename.dirname path);
  match Hashtbl.find_opt t.nodes path with
  | Some { data = None; _ } -> raise (Sys_error (path ^ ": Is a directory"))
  | _ -> Hashtbl.replace t.nodes path (node ~readonly (Some data))

let remove t path =
  Mutex.protect t.guard @@ fun () ->
  Hashtbl.filter_map_inplace
    (fun p n ->
      if
        p <> "/"
        && (p = path || String.starts_with ~prefix:(if path = "/" then "/" else path ^ "/") p)
      then None
      else Some n)
    t.nodes

let list t dir =
  Mutex.protect t.guard @@ fun () ->
  match Hashtbl.find_opt t.nodes dir with
  | Some { data = None; _ } ->
      Some
        (Hashtbl.fold
           (fun path n acc ->
             if path <> dir && Filename.dirname path = dir then
               (Filename.basename path, n.metadata) :: acc
             else acc)
           t.nodes []
        |> List.sort compare)
  | _ -> None
