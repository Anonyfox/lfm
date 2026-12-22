type stamp = { size : int; mtime : float; ctime : float; ino : int; dev : int }

let stamp_of_stats (st : Unix.stats) =
  { size = st.st_size; mtime = st.st_mtime; ctime = st.st_ctime; ino = st.st_ino; dev = st.st_dev }

type kind = File | Dir | Link | Other
type entry = { name : string; kind : kind; stamp : stamp }

type observation =
  | Lookup of stamp option
  | Contents of stamp * string
  | Identity of (int * int) option
  | Names of string list
  | Listing of bool * (string * kind) list option
  | Real of string option

let observer = Thread_local.create ()
let observing () = Thread_local.get observer
let observing_with callback f = Thread_local.with_value observer callback f
let observe file event = Option.iter (fun record -> record file event) (observing ())

(* Lexically: "." and empty segments dropped, ".." taking the segment before it (never above "/"). *)
let normalize p =
  let parts =
    List.fold_left
      (fun acc seg ->
        match (seg, acc) with
        | ("" | "."), _ -> acc
        | "..", _ :: r -> r
        | "..", [] -> []
        | s, _ -> s :: acc)
      [] (String.split_on_char '/' p)
  in
  "/" ^ String.concat "/" (List.rev parts)

let absolute ?cwd p =
  normalize
    (if Filename.is_relative p then
       Filename.concat (match cwd with Some c -> c | None -> Sys.getcwd ()) p
     else p)

let backend = Thread_local.create ()

let inherit_backend () =
  let tree = Thread_local.get backend in
  fun f -> Thread_local.with_value backend tree f

let with_memory files f =
  let tree = Memory_fs.create () in
  Memory_fs.mkdir tree (absolute ".");
  List.iter (fun (path, data) -> Memory_fs.write tree ~readonly:false (absolute path) data) files;
  Thread_local.with_value backend (Some tree) f

let raw_stat path =
  match Thread_local.get backend with
  | None -> Unix.stat path
  | Some t -> Memory_fs.stat t (absolute path)

let lstat path =
  match Thread_local.get backend with
  | None -> Unix.lstat path
  | Some t -> Memory_fs.stat t (absolute path)

let resolve path =
  match Thread_local.get backend with
  | None -> Unix.realpath path
  | Some t ->
      let name = absolute path in
      ignore (Memory_fs.stat t name);
      name

let stat f =
  match raw_stat f with
  | st ->
      observe f (Lookup (Some (stamp_of_stats st)));
      st
  | exception (Unix.Unix_error _ as exn) ->
      observe f (Lookup None);
      raise exn

let identity f =
  let id =
    try
      let st = raw_stat f in
      Some (st.st_dev, st.st_ino)
    with Unix.Unix_error _ -> None
  in
  observe f (Identity id);
  id

let exists f =
  try
    ignore (stat f);
    true
  with Unix.Unix_error _ -> false

let directory f = try (stat f).st_kind = Unix.S_DIR with Unix.Unix_error _ -> false

let realpath f =
  match resolve f with
  | path ->
      observe f (Real (Some path));
      path
  | exception (Unix.Unix_error _ as exn) ->
      observe f (Real None);
      raise exn

let stamp f =
  match stat f with st -> Some (stamp_of_stats st) | exception Unix.Unix_error _ -> None

(* The bytes with the stamp of the very file they were read from (lfm_files_stubs.c). *)
external disk_read : string -> string * stamp = "lfm_fs_read"

let read_exn f =
  match Thread_local.get backend with
  | Some tree -> (
      match Memory_fs.read tree (absolute f) with
      | st, bytes ->
          observe f (Contents (stamp_of_stats st, bytes));
          bytes
      | exception (Sys_error _ as exn) ->
          observe f (Lookup None);
          raise exn)
  | None -> (
      match (disk_read f, observing ()) with
      | (bytes, _), None -> bytes
      | (bytes, stamp), Some record ->
          (* The recorder hashes recent bytes before discarding them. *)
          record f (Contents (stamp, bytes));
          bytes
      | exception (Sys_error _ as exn) ->
          (* When open raced creation, an absent read must be retried even if the file is already
             there again. *)
          observe f (Lookup None);
          raise exn)

external clock : unit -> float = "lfm_fs_clock"

let settled ~now s = s.mtime < now -. 2. && s.ctime < now -. 2.

(* A settled file's stamp names its content, so its digest is taken once per process however many
   stages ask (the source digest, then the media cache). A file changed in the last seconds is
   hashed every time: it may change again under the same stamp. *)
let digests : (stamp, Digest.t) Hashtbl.t = Hashtbl.create 256
let digests_guard = Mutex.create ()

let digest ?stamp:known f =
  match Thread_local.get backend with
  | Some _ -> Digest.string (read_exn f)
  | None -> (
      let known = match known with None -> stamp f | known -> known in
      let find s = Mutex.protect digests_guard (fun () -> Hashtbl.find_opt digests s) in
      match Option.bind known find with
      | Some d -> d
      | None ->
          let now = Unix.gettimeofday () in
          let d = Digest.file f in
          (match known with
          | Some s when settled ~now s && stamp f = known ->
              Mutex.protect digests_guard (fun () -> Hashtbl.replace digests s d)
          | _ -> ());
          d)

let read f = try Some (read_exn f) with Sys_error _ -> None

let temporary name =
  String.starts_with ~prefix:".#" name
  || String.ends_with ~suffix:"~" name
  || String.ends_with ~suffix:".swp" name

let stamp_text s = Printf.sprintf "%d:%h:%h:%d:%d" s.size s.mtime s.ctime s.ino s.dev

let stamp_of_text t =
  match String.split_on_char ':' t with
  | [ size; mtime; ctime; ino; dev ] -> (
      match
        ( int_of_string_opt size,
          float_of_string_opt mtime,
          float_of_string_opt ctime,
          int_of_string_opt ino,
          int_of_string_opt dev )
      with
      | Some size, Some mtime, Some ctime, Some ino, Some dev ->
          Some { size; mtime; ctime; ino; dev }
      | _ -> None)
  | _ -> None

let read_age ~now =
  (* The clock can give the last write and the start of the run the
     same tick. Only the memory backend has a precise replacement order. *)
  match Thread_local.get backend with
  | None ->
      fun s ->
        if settled ~now s then `Settled
        else if s.mtime >= now || s.ctime >= now then `Racy
        else `Recent
  | Some tree ->
      let first = Memory_fs.next_inode tree in
      fun s -> if s.ino >= first then `Racy else if settled ~now s then `Settled else `Recent

let%test "a file written after the clock is read is never older than it" =
  Lfm_testkit.with_temp_dir "lfm-clock" @@ fun d ->
  let f = Filename.concat d "f" in
  let write () = Out_channel.with_open_bin f (fun oc -> output_string oc "x") in
  let after () =
    let now = clock () in
    write ();
    let s = Option.get (stamp f) in
    s.mtime >= now && s.ctime >= now && read_age ~now s = `Racy
  in
  List.for_all (fun _ -> after ()) (List.init 100 Fun.id)

let%test "a stamp round-trips as text; a file changed just now is not settled" =
  let s = { size = 3; mtime = 1.5; ctime = 1.75; ino = 7; dev = 1 } in
  stamp_of_text (stamp_text s) = Some s
  && stamp_of_text "1:2" = None
  && settled ~now:10. s
  && not (settled ~now:3. s)

(* A component that exists as a file is an error here, where it is, not a confusing one later. *)
let rec disk_mkdir d =
  if d <> "" then
    match (Unix.stat d).st_kind with
    | S_DIR -> ()
    | _ -> raise (Sys_error (d ^ ": exists and is not a folder"))
    | exception Unix.Unix_error _ -> (
        let up = Filename.dirname d in
        if up <> d then disk_mkdir up;
        (* Another domain or process may have made it meanwhile. *)
        try Sys.mkdir d 0o755 with Sys_error _ when Sys.file_exists d && Sys.is_directory d -> ())

let mkdir_p d =
  match Thread_local.get backend with
  | None -> disk_mkdir d
  | Some tree -> Memory_fs.mkdir tree (absolute d)

(* Unique per write, including writers in other domains and system threads. *)
let writes = Atomic.make 0

let tmp_name target =
  Printf.sprintf "%s.%d.%d.tmp" target (Unix.getpid ()) (Atomic.fetch_and_add writes 1)

(* Data and name on the disk before the call returns: the file, then its folder's entry. A folder
   that cannot be synced (some file systems refuse) leaves the rename as durable as it gets. *)
let sync_file f =
  let fd = Unix.openfile f [ Unix.O_RDONLY; Unix.O_CLOEXEC ] 0 in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () -> Unix.fsync fd)

let sync_folder d = try sync_file d with Unix.Unix_error _ -> ()

let write_atomic ?(readonly = false) ?(through_link = false) ?(durable = false) f s =
  match Thread_local.get backend with
  | Some tree -> Memory_fs.write tree ~readonly (absolute f) s
  | None -> (
      (* Only where asked is a link written through: the user's own config, kept as a link by stow or
     chezmoi. Anywhere else a link is replaced, so a link planted in a project (.lfm/index pointing
     at a shell profile) never makes lfm write outside it. A dangling link is replaced. *)
      let was = try Some (Unix.lstat f) with Unix.Unix_error _ -> None in
      let f, was =
        match was with
        | Some { st_kind = S_LNK; _ } -> (
            let real = try Unix.realpath f with Unix.Unix_error _ -> f in
            ( (if through_link then real else f),
              try Some (Unix.stat real) with Unix.Unix_error _ -> None ))
        | was -> (f, was)
      in
      let tmp = tmp_name f in
      (* Its folder is there but for the first file in it: made only when missing, which also says
         what stands in the way. *)
      let create () =
        try Out_channel.open_bin tmp
        with Sys_error _ ->
          mkdir_p (Filename.dirname f);
          Out_channel.open_bin tmp
      in
      (* A failed write (a full disk) or rename leaves no temporary file behind. *)
      try
        let oc = create () in
        Fun.protect
          ~finally:(fun () -> Out_channel.close_noerr oc)
          (fun () ->
            Out_channel.output_string oc s;
            Out_channel.close oc);
        (* A file that exists keeps its permissions: a config only its owner may read stays so. *)
        if readonly then Unix.chmod tmp ((Unix.stat tmp).st_perm land 0o555)
        else Option.iter (fun (st : Unix.stats) -> Unix.chmod tmp st.st_perm) was;
        if durable then sync_file tmp;
        Sys.rename tmp f;
        if durable then sync_folder (Filename.dirname f)
      with e ->
        let bt = Printexc.get_raw_backtrace () in
        (try Sys.remove tmp with Sys_error _ -> ());
        Printexc.raise_with_backtrace e bt)

(* Something else may remove a part first (another cleanup, a user): what is gone is done. *)
let install path data = write_atomic ~readonly:true path data

let entries dir =
  let names =
    match Thread_local.get backend with
    | Some tree -> Option.fold ~none:[] ~some:(List.map fst) (Memory_fs.list tree (absolute dir))
    | None -> (
        match Sys.readdir dir with
        | names ->
            Array.sort compare names;
            Array.to_list names
        | exception Sys_error _ -> [])
  in
  observe dir (Names names);
  names

let rec rm_rf p =
  match Thread_local.get backend with
  | Some tree -> Memory_fs.remove tree (absolute p)
  | None -> (
      let gone f = try f () with Unix.Unix_error (ENOENT, _, _) -> () in
      match Unix.lstat p with
      | { st_kind = S_DIR; _ } ->
          (match Sys.readdir p with
          | names -> Array.iter (fun n -> rm_rf (Filename.concat p n)) names
          | exception Sys_error _ when not (Sys.file_exists p) -> ());
          gone (fun () -> Unix.rmdir p)
      | _ -> gone (fun () -> Unix.unlink p)
      | exception Unix.Unix_error (ENOENT, _, _) -> ())

external dir_list : string -> bool -> (string * int * int * float * float * int * int) array option
  = "lfm_dir_list"

let listing = Option.map (fun es -> List.map (fun e -> (e.name, e.kind)) es |> List.sort compare)

let list ?(follow = true) dir =
  let result =
    match Thread_local.get backend with
    | Some t ->
        Option.map
          (List.map (fun (name, st) ->
               {
                 name;
                 kind = (if st.Unix.st_kind = S_DIR then Dir else File);
                 stamp = stamp_of_stats st;
               }))
          (Memory_fs.list t (absolute dir))
    | None ->
        Option.map
          (fun a ->
            Array.fold_right
              (fun (name, k, size, mtime, ctime, ino, dev) acc ->
                let kind = match k with 0 -> File | 1 -> Dir | 2 -> Link | _ -> Other in
                { name; kind; stamp = { size; mtime; ctime; ino; dev } } :: acc)
              a [])
          (dir_list dir follow)
  in
  Option.iter (fun record -> record dir (Listing (follow, listing result))) (observing ());
  result

let walk ?visit ?(follow = false) ?(enter = fun _ -> true) dir =
  (* Folders already walked, by device and inode: a symlink cycle is walked once. *)
  let walked = Hashtbl.create 64 in
  let rec folder rel (s : stamp) acc =
    if Hashtbl.mem walked (s.dev, s.ino) then acc
    else (
      Hashtbl.replace walked (s.dev, s.ino) ();
      let path = if rel = "" then dir else Filename.concat dir rel in
      let entries =
        match visit with
        | None -> list ~follow path
        | Some inspect ->
            let raw = list ~follow:false path in
            inspect path raw;
            if not follow then raw
            else
              Option.map
                (List.filter_map (fun e ->
                     if e.kind <> Link then Some e
                     else
                       match stat (Filename.concat path e.name) with
                       | st ->
                           let kind =
                             match st.st_kind with S_REG -> File | S_DIR -> Dir | _ -> Other
                           in
                           Some { e with kind; stamp = stamp_of_stats st }
                       | exception Unix.Unix_error _ -> None))
                raw
      in
      match entries with
      | Some entries ->
          List.fold_left
            (fun acc e ->
              let r = if rel = "" then e.name else Filename.concat rel e.name in
              match e.kind with
              | Dir -> if enter r then folder r e.stamp acc else (r, e) :: acc
              (* Files only: a FIFO or socket would block or fail the reader. Without [follow], a
                 symlink is an entry of its own. *)
              | File | Link -> (r, e) :: acc
              | Other -> acc)
            acc entries
      | None -> acc)
  in
  (* The folder itself is followed even without [follow]: a link to a folder is that folder. *)
  match stat dir with
  | { st_kind = S_DIR; _ } as st ->
      List.sort (fun (a, _) (b, _) -> compare a b) (folder "" (stamp_of_stats st) [])
  | _ | (exception Unix.Unix_error _) -> []

let files_under ?follow ?enter dir = List.map fst (walk ?follow ?enter dir)

let with_temp_tree prefix f =
  let root = Printf.sprintf "/%s-%d" prefix (Memory_fs.fresh ()) in
  let run () =
    mkdir_p root;
    f root
  in
  if Option.is_some (Thread_local.get backend) then run () else with_memory [] run

(* Snapshot a runner's declared inputs once. Each invocation gets its
   own mutable tree and shares only immutable strings with other tests. *)
let fixture_files =
  let guard = Mutex.create () and snapshots = Hashtbl.create 4 in
  fun dir ->
    let dir = absolute dir in
    let files =
      Mutex.protect guard (fun () ->
          match Hashtbl.find_opt snapshots dir with
          | Some files -> files
          | None ->
              let files =
                files_under ~follow:true dir
                |> List.map (fun relative ->
                    let path = Filename.concat dir relative in
                    (path, read_exn path))
              in
              Hashtbl.add snapshots dir files;
              files)
    in
    files

let fixture_tree dir run = with_memory (fixture_files dir) run

let%test "memory trees isolate missing reads, worker edits and exceptions" =
  let file = "testdata/file" in
  with_memory [ (file, "outer") ] @@ fun () ->
  let before = stamp file in
  let worker = inherit_backend () in
  let job = Domain.spawn (fun () -> worker (fun () -> write_atomic file "inner")) in
  Domain.join job;
  let isolated =
    try
      with_memory [] (fun () ->
          assert (not (exists file));
          raise Exit)
    with Exit -> true
  in
  let ok =
    isolated
    && before <> stamp file
    && read file = Some "inner"
    && files_under "testdata" = [ "file" ]
    && realpath file = absolute file
  in
  rm_rf "testdata";
  ok && (not (exists file)) && list "testdata" = None

let%test "a file is read whole with its stamp at every size, and a missing one or a folder raises" =
  Lfm_testkit.with_temp_dir "lfm-fs" @@ fun dir ->
  let f = Filename.concat dir "f" in
  let raises ?(names = f) path =
    match read_exn path with
    | _ -> false
    | exception Sys_error m -> String.starts_with ~prefix:(names ^ ": ") m
  in
  List.for_all
    (fun n ->
      let data = String.init n (fun i -> Char.chr (i * 7 land 255)) in
      write_atomic f data;
      disk_read f = (data, Option.get (stamp f)) && digest f = Digest.string data)
    [ 0; 1; 32767; 32768; 32769; 200_000 ]
  && raises ~names:(f ^ "g") (f ^ "g")
  && raises (f ^ "\000x")
  && raises ~names:dir dir

let%test "a settled file is hashed once per process, a changed one again" =
  Lfm_testkit.with_temp_dir "lfm-fs" @@ fun dir ->
  let f = Filename.concat dir "f" in
  write_atomic f "one";
  let s = Option.get (stamp f) in
  let first = digest f in
  let fresh = not (Hashtbl.mem digests s) in
  write_atomic f "two";
  fresh && first = Digest.string "one" && digest f = Digest.string "two"

let%test "absolute" =
  absolute ~cwd:"/a/b" "." = "/a/b"
  && absolute ~cwd:"/a/b" "c/" = "/a/b/c"
  && absolute ~cwd:"/a/b" ".." = "/a"
  && absolute ~cwd:"/a" "../../x" = "/x"
  && absolute "/p//q/./r/" = "/p/q/r"
  && absolute ~cwd:"/" "." = "/"

let is_under ~dir p =
  p = dir
  ||
  if dir = "/" then String.starts_with ~prefix:"/" p else String.starts_with ~prefix:(dir ^ "/") p

let relative ~base p =
  let base = if String.ends_with ~suffix:"/" base then base else base ^ "/" in
  match Text.drop_prefix ~prefix:base p with Some r when r <> "" -> r | _ -> p

let%test "everything absolute is under the root folder" =
  is_under ~dir:"/" "/a/b" && is_under ~dir:"/a" "/a/b" && not (is_under ~dir:"/a" "/ab")

let%test "relative" =
  relative ~base:"/a" "/a/b/c" = "b/c"
  && relative ~base:"/a/" "/a/b" = "b"
  && relative ~base:"/a" "/ab/c" = "/ab/c"
  && relative ~base:"/a" "/a" = "/a"

let%test "write, list, remove" =
  Lfm_testkit.with_temp_dir "lfm-fs" (fun d ->
      write_atomic (Filename.concat d "a/b/c.txt") "x";
      write_atomic (Filename.concat d "a/d.txt") "y";
      files_under d = [ "a/b/c.txt"; "a/d.txt" ]
      && read (Filename.concat d "a/d.txt") = Some "y"
      &&
      (rm_rf (Filename.concat d "a");
       files_under d = []))

let%test "a folder's entries carry the stamps Unix.stat gives; links followed or not" =
  Lfm_testkit.with_temp_dir "lfm-fs" @@ fun d ->
  write_atomic (Filename.concat d "a.txt") "hello";
  write_atomic (Filename.concat d "sub/b.txt") "x";
  Unix.symlink "a.txt" (Filename.concat d "link");
  Unix.symlink "missing" (Filename.concat d "dangling");
  let stat f = stamp_of_stats (Unix.stat (Filename.concat d f)) in
  let by name l = List.find (fun e -> e.name = name) l in
  match (list d, list ~follow:false d) with
  | Some followed, Some own ->
      List.length followed = 3
      && (by "a.txt" followed).kind = File
      && (by "a.txt" followed).stamp = stat "a.txt"
      && (by "link" followed).stamp = stat "a.txt"
      && (by "sub" followed).kind = Dir
      && (let s = (by "sub" followed).stamp and t = stat "sub" in
          s.ino = t.ino && s.dev = t.dev && s.mtime = t.mtime)
      && (by "link" own).kind = Link && (by "dangling" own).kind = Link
      && list (Filename.concat d "a.txt") = None
  | _ -> false

let%test "files_under lists files, never FIFOs, and walks a symlink cycle once" =
  Lfm_testkit.with_temp_dir "lfm-fs" @@ fun d ->
  write_atomic (Filename.concat d "a/b.txt") "x";
  Unix.mkfifo (Filename.concat d "pipe") 0o600;
  Unix.symlink ".." (Filename.concat d "a/up");
  files_under d = [ "a/b.txt"; "a/up" ] && files_under ~follow:true d = [ "a/b.txt" ]

let%test "a folder or a write below a file says what is in the way" =
  Lfm_testkit.with_temp_dir "lfm-fs" @@ fun d ->
  write_atomic (Filename.concat d "f") "x";
  let refused f =
    match f (Filename.concat d "f/g") with
    | () -> false
    | exception Sys_error m -> Text.contains m "not a folder"
  in
  refused mkdir_p && refused (fun g -> write_atomic (Filename.concat g "h") "y")

let%test "a folder reached through a symlink is listed; rm_rf of what is gone is done" =
  Lfm_testkit.with_temp_dir "lfm-fs" @@ fun d ->
  write_atomic (Filename.concat d "real/a.txt") "a";
  Unix.symlink (Filename.concat d "real") (Filename.concat d "link");
  files_under (Filename.concat d "link") = [ "a.txt" ]
  &&
  (rm_rf (Filename.concat d "nothing");
   rm_rf (Filename.concat d "real");
   not (Sys.file_exists (Filename.concat d "real")))

let%test "a write keeps a link and the permissions of what it replaces" =
  Lfm_testkit.with_temp_dir "lfm-fs" @@ fun d ->
  let real = Filename.concat d "real.json" and link = Filename.concat d "link.json" in
  write_atomic real "one";
  Unix.chmod real 0o600;
  Unix.symlink real link;
  write_atomic ~through_link:true link "two";
  let kept = (Unix.lstat link).st_kind = S_LNK && read real = Some "two" in
  (* Not asked: the link itself is replaced, the file it named untouched. *)
  write_atomic link "three";
  kept && (Unix.stat real).st_perm = 0o600 && (Unix.lstat link).st_kind = S_REG
  && read real = Some "two"

let%test "a durable write is a write, synced" =
  Lfm_testkit.with_temp_dir "lfm-fs" @@ fun d ->
  let f = Filename.concat d "a/b.json" in
  write_atomic ~durable:true f "one";
  write_atomic ~durable:true f "two";
  read f = Some "two" && Sys.readdir (Filename.dirname f) = [| "b.json" |]

external exchange_errno : string -> string -> int = "lfm_fs_exchange"

(* A path with a NUL byte would be cut short in C: refused before it gets there. *)
let exchange a b =
  if String.contains a '\000' || String.contains b '\000' then Error "a path holds a NUL byte"
  else if Option.is_some (Thread_local.get backend) then Error "no atomic exchange in memory"
  else
    match exchange_errno a b with
    | 0 -> Ok ()
    | e -> Error (Printf.sprintf "cannot exchange %s and %s (errno %d)" a b e)

let%test "exchange swaps two folders in one step" =
  Lfm_testkit.with_temp_dir "lfm-xchg" @@ fun d ->
  let a = Filename.concat d "a" and b = Filename.concat d "b" in
  write_atomic (Filename.concat a "f") "A";
  write_atomic (Filename.concat b "f") "B";
  match exchange a b with
  | Ok () -> read (Filename.concat a "f") = Some "B" && read (Filename.concat b "f") = Some "A"
  | Error _ -> false

let unlink path =
  match Thread_local.get backend with
  | None -> Sys.remove path
  | Some t ->
      let file = absolute path in
      if (Memory_fs.stat t file).st_kind = Unix.S_DIR then raise (Sys_error path);
      Memory_fs.remove t file

let entropy count = In_channel.with_open_bin "/dev/urandom" (fun ic -> really_input_string ic count)

let with_cookie path ~register wait =
  if Option.is_some (Thread_local.get backend) then false
  else
    let fd = Unix.openfile path [ O_CLOEXEC; O_WRONLY; O_CREAT; O_EXCL ] 0o600 in
    Fun.protect ~finally:(fun () ->
        Unix.close fd;
        try Unix.unlink path with Unix.Unix_error (ENOENT, _, _) -> ())
    @@ fun () ->
    Fun.protect ~finally:(fun () -> ignore (register fd "")) @@ fun () ->
    register fd path && Unix.single_write_substring fd "!" 0 1 = 1 && wait ()
