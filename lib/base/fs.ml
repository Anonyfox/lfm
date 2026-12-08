let read f = try Some (In_channel.with_open_bin f In_channel.input_all) with Sys_error _ -> None

type stamp = { size : int; mtime : float; ctime : float; ino : int; dev : int }

let stamp_of_stats (st : Unix.stats) =
  { size = st.st_size; mtime = st.st_mtime; ctime = st.st_ctime; ino = st.st_ino; dev = st.st_dev }

let stamp f =
  match Unix.stat f with st -> Some (stamp_of_stats st) | exception Unix.Unix_error _ -> None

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

let settled ~now s = s.mtime < now -. 2. && s.ctime < now -. 2.

let%test "a stamp round-trips as text; a file changed just now is not settled" =
  let s = { size = 3; mtime = 1.5; ctime = 1.75; ino = 7; dev = 1 } in
  stamp_of_text (stamp_text s) = Some s
  && stamp_of_text "1:2" = None
  && settled ~now:10. s
  && not (settled ~now:3. s)
[@@ocamlformat "disable"]

(* A component that exists as a file is an error here, where it is, not a confusing one later. *)
let rec mkdir_p d =
  if d <> "" && d <> "." && d <> "/" && Sys.file_exists d && not (Sys.is_directory d) then
    raise (Sys_error (d ^ ": exists and is not a folder"))
  else if d <> "" && d <> "." && d <> "/" && not (Sys.file_exists d) then (
    mkdir_p (Filename.dirname d);
    (* Another domain or process may have made it meanwhile. *)
    try Sys.mkdir d 0o755 with Sys_error _ when Sys.file_exists d && Sys.is_directory d -> ())

(* Unique per process and domain, so parallel writers of the same target never share a temp file. *)
(* Unique per write in this process: domains and system threads may write the same target at once. *)
let writes = Atomic.make 0

let tmp_name target =
  Printf.sprintf "%s.%d.%d.tmp" target (Unix.getpid ()) (Atomic.fetch_and_add writes 1)

(* Data and name on the disk before the call returns: the file, then its folder's entry. A folder
   that cannot be synced (some file systems refuse) leaves the rename as durable as it gets. *)
let sync_file f =
  let fd = Unix.openfile f [ Unix.O_RDONLY; Unix.O_CLOEXEC ] 0 in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () -> Unix.fsync fd)

let sync_folder d = try sync_file d with Unix.Unix_error _ -> ()

let write_atomic ?(through_link = false) ?(durable = false) f s =
  (* Only where asked is a link written through: the user's own config, kept as a link by stow or
     chezmoi. Anywhere else a link is replaced, so a link planted in a project (.lfm/index pointing
     at a shell profile) never makes lfm write outside it. A dangling link is replaced. *)
  let f =
    match Unix.lstat f with
    | { st_kind = S_LNK; _ } when through_link -> (
        try Unix.realpath f with Unix.Unix_error _ -> f)
    | _ | (exception Unix.Unix_error _) -> f
  in
  mkdir_p (Filename.dirname f);
  let tmp = tmp_name f in
  (* A file that exists keeps its permissions: a config only its owner may read stays so. *)
  let perm = match Unix.stat f with st -> Some st.st_perm | exception Unix.Unix_error _ -> None in
  (* A failed write (a full disk) or rename leaves no temporary file behind. *)
  try
    Out_channel.with_open_bin tmp (fun oc -> Out_channel.output_string oc s);
    Option.iter (Unix.chmod tmp) perm;
    if durable then sync_file tmp;
    Sys.rename tmp f;
    if durable then sync_folder (Filename.dirname f)
  with e ->
    let bt = Printexc.get_raw_backtrace () in
    (try Sys.remove tmp with Sys_error _ -> ());
    Printexc.raise_with_backtrace e bt

external exchange_errno : string -> string -> int = "lfm_fs_exchange"

(* A path with a NUL byte would be cut short in C: refused before it gets there. *)
let exchange a b =
  if String.contains a '\000' || String.contains b '\000' then Error "a path holds a NUL byte"
  else
    match exchange_errno a b with
    | 0 -> Ok ()
    | e -> Error (Printf.sprintf "cannot exchange %s and %s (errno %d)" a b e)

(* Something else may remove a part first (another cleanup, a user): what is gone is done. *)
let rec rm_rf p =
  let gone f = try f () with Unix.Unix_error (ENOENT, _, _) -> () in
  match Unix.lstat p with
  | { st_kind = S_DIR; _ } ->
      (match Sys.readdir p with
      | names -> Array.iter (fun n -> rm_rf (Filename.concat p n)) names
      | exception Sys_error _ when not (Sys.file_exists p) -> ());
      gone (fun () -> Unix.rmdir p)
  | _ -> gone (fun () -> Unix.unlink p)
  | exception Unix.Unix_error (ENOENT, _, _) -> ()

let files_under ?(follow = false) ?(enter = fun _ -> true) dir =
  (* Folders already walked, by device and inode: a symlink cycle is walked once. *)
  let walked = Hashtbl.create 16 in
  let stat = if follow then Unix.stat else Unix.lstat in
  let rec folder rel (st : Unix.stats) acc =
    if Hashtbl.mem walked (st.st_dev, st.st_ino) then acc
    else (
      Hashtbl.replace walked (st.st_dev, st.st_ino) ();
      match Sys.readdir (if rel = "" then dir else Filename.concat dir rel) with
      | names ->
          Array.fold_left
            (fun acc n ->
              let r = if rel = "" then n else Filename.concat rel n in
              match stat (Filename.concat dir r) with
              | { st_kind = S_DIR; _ } as st -> if enter r then folder r st acc else r :: acc
              (* Files only: a FIFO or socket would block or fail the reader. Without [follow], a
                 symlink is an entry of its own. *)
              | { st_kind = S_REG | S_LNK; _ } -> r :: acc
              | _ -> acc
              | exception Unix.Unix_error _ -> acc)
            acc names
      | exception Sys_error _ -> acc)
  in
  (* The folder itself is followed even without [follow]: a link to a folder is that folder. *)
  match Unix.stat dir with
  | { st_kind = S_DIR; _ } as st -> List.sort compare (folder "" st [])
  | _ | (exception Unix.Unix_error _) -> []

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

let%test "files_under lists files, never FIFOs, and walks a symlink cycle once" =
  Lfm_testkit.with_temp_dir "lfm-fs" @@ fun d ->
  write_atomic (Filename.concat d "a/b.txt") "x";
  Unix.mkfifo (Filename.concat d "pipe") 0o600;
  Unix.symlink ".." (Filename.concat d "a/up");
  files_under d = [ "a/b.txt"; "a/up" ] && files_under ~follow:true d = [ "a/b.txt" ]

let%test "exchange swaps two folders in one step" =
  Lfm_testkit.with_temp_dir "lfm-xchg" @@ fun d ->
  let a = Filename.concat d "a" and b = Filename.concat d "b" in
  write_atomic (Filename.concat a "f") "A";
  write_atomic (Filename.concat b "f") "B";
  match exchange a b with
  | Ok () -> read (Filename.concat a "f") = Some "B" && read (Filename.concat b "f") = Some "A"
  | Error _ -> false

let%test "mkdir_p refuses a file in the way" =
  Lfm_testkit.with_temp_dir "lfm-fs" @@ fun d ->
  write_atomic (Filename.concat d "f") "x";
  match mkdir_p (Filename.concat d "f/g") with
  | () -> false
  | exception Sys_error m -> Text.contains m "not a folder"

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
