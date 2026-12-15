(* Per-site state follows the checkout. Only information shared between sites
   and processes belongs in the user's private temporary directory. *)
open Lfm_base

let base_for = Atomic.make None

let with_base dir f =
  let was = Atomic.exchange base_for (Some dir) in
  Fun.protect ~finally:(fun () -> Atomic.set base_for was) f

let root (p : Lfm_site.Discover.project) =
  match p with Standalone pg -> pg.dir | Site { root; _ } -> root

let dir root = Filename.concat root ".lfm/agent"
let file root name = Filename.concat (dir root) name

let folder path =
  (try Unix.mkdir path 0o700 with Unix.Unix_error (EEXIST, _, _) -> ());
  let st = Unix.lstat path in
  if st.st_kind <> S_DIR then raise (Sys_error (path ^ " is not a directory"));
  st

let temporary () =
  let uid = Unix.geteuid () in
  let path =
    match Atomic.get base_for with
    | Some d -> d
    | None -> Filename.concat (Filename.get_temp_dir_name ()) ("lfm-" ^ string_of_int uid)
  in
  let st = folder path in
  if st.st_uid <> uid || st.st_perm land 0o077 <> 0 then
    raise (Sys_error (path ^ " is not private to this user"));
  path

let shared name = Filename.concat (temporary ()) name

(* Hooks and compiles are short-lived. Leave the first failure where a later
   status process can pick it up, even if the site itself is read-only. *)
let reported = Atomic.make false

let fault message =
  Rule.report Base_rules.internal
    ("Cannot write agent state: " ^ message)
    ~fix:"Check permissions and free space in .lfm/agent and the temporary folder."

let failure exn =
  if Atomic.compare_and_set reported false true then
    let message = match exn with Sys_error s -> s | _ -> Printexc.to_string exn in
    try
      let path = shared ("faults/" ^ string_of_int (Unix.getpid ())) in
      Fs.write_atomic path message
    with Sys_error _ | Unix.Unix_error _ ->
      prerr_endline ("lfm.internal: " ^ (fault message).message)

let guard ~default f =
  try f ()
  with (Sys_error _ | Unix.Unix_error _) as e ->
    failure e;
    default

let faults () =
  try
    let d = shared "faults" in
    List.filter_map
      (fun name ->
        let path = Filename.concat d name in
        if int_of_string_opt name = None then None
        else
          match Fs.read path with
          | None -> None
          | Some message -> (
              try
                Unix.unlink path;
                Some (fault message)
              with Unix.Unix_error (ENOENT, _, _) -> None))
      (Fs.entries d)
  with (Sys_error _ | Unix.Unix_error _) as e -> [ fault (Printexc.to_string e) ]

(* Do not follow a link planted at an agent directory, or recreate a
   vanished checkout just because a session once touched it. *)
let prepare root =
  ignore (folder (Filename.concat root ".lfm"));
  ignore (folder (dir root))

let write root path bytes =
  guard ~default:() @@ fun () ->
  prepare root;
  if Filename.dirname path <> dir root then ignore (folder (Filename.dirname path));
  Fs.write_atomic path bytes

(* Local caches have a version and a checksum. A torn or obsolete record
   is a miss. Only plain bytes cross the decoder, never marshalled values. *)
let save root path version data =
  match Lfm_native.Deflate.compress [ data ] with
  | Ok [ (compressed, _) ] -> write root path (version ^ Digest.string data ^ compressed)
  | _ -> failure (Sys_error ("Cannot compress " ^ path))

let load path version =
  let start = String.length version in
  match Fs.read path with
  | Some bytes when String.length bytes >= start + 16 && String.starts_with ~prefix:version bytes
    -> (
      let raw = String.sub bytes (start + 16) (String.length bytes - start - 16) in
      match Zip.inflate ~limit:(128 * 1024 * 1024) raw with
      | Ok data when Digest.string data = String.sub bytes start 16 -> Some data
      | _ -> None)
  | _ -> None

(* Three journals, each with a current and a previous segment. *)
let rotate_at = 256 * 1024

let append_line path line =
  Out_channel.with_open_gen [ Open_append; Open_creat; Open_binary ] 0o600 path (fun oc ->
      output_string oc (line ^ "\n"))

let append root name line =
  guard ~default:() @@ fun () ->
  prepare root;
  let f = file root name in
  (match Unix.lstat f with
  | st when st.st_kind <> S_REG || st.st_nlink <> 1 ->
      raise (Sys_error (f ^ " is not a private log"))
  | st when st.st_size >= rotate_at -> Unix.rename f (f ^ ".1")
  | _ | (exception Unix.Unix_error (ENOENT, _, _)) -> ());
  append_line f line

let remove path =
  guard ~default:() (fun () -> try Unix.unlink path with Unix.Unix_error (ENOENT, _, _) -> ())

(* Files of one agent session each (claims, the sites it touched, what it saw): every hook is a fresh
   process, so the clock picks about one call in 64 to remove those older than [older_than] seconds.
   Nothing grows without bound, and no call pays for it often. *)
(* Only remove our own cursor files, never anything through a symlink
   in an untrusted checkout. *)
let sweep ?root dir ~older_than =
  let now = Unix.gettimeofday () in
  let inside () =
    match root with
    | None -> true
    | Some site -> (
        try Unix.realpath dir = Filename.concat (Unix.realpath site) ".lfm/agent/cursors"
        with Unix.Unix_error _ -> false)
  in
  if int_of_float (now *. 1e6) mod 64 = 0 && inside () then
    Array.iter
      (fun n ->
        let f = Filename.concat dir n in
        match Unix.lstat f with
        | { st_kind = S_REG; st_mtime; _ } when now -. st_mtime > older_than -> remove f
        | _ | (exception Unix.Unix_error _) -> ())
      (try Sys.readdir dir with Sys_error _ -> [||])

(* A session can work in several checkouts. Its file list survives deletion
   of a site's ledger and carries no verdict or findings. *)
let work id = shared ("sessions/" ^ Digest.to_hex (Digest.string id) ^ ".files")

let remember ~root id file =
  guard ~default:() @@ fun () ->
  let path = work id in
  Fs.mkdir_p (Filename.dirname path);
  append_line path (Json.to_string (`List [ `String root; `String file ]))

let owned ~root id =
  guard ~default:[] @@ fun () ->
  match Fs.read (work id) with
  | None -> []
  | Some bytes ->
      String.split_on_char '\n' bytes
      |> List.filter_map (fun line ->
          match Json.of_string line with
          | Ok (`List [ `String site; `String path ]) when root = site && Fs.is_under ~dir:root path
            ->
              Some path
          | _ -> None)

let forget id = guard ~default:() (fun () -> remove (work id))

(* Records are a directory of addresses, never evidence of life. *)
let directory = "devs"

let register root =
  guard ~default:ignore @@ fun () ->
  let path = Filename.concat (shared directory) (string_of_int (Unix.getpid ())) in
  Fs.write_atomic path root;
  fun () -> remove path

let registered () =
  guard ~default:[] @@ fun () ->
  let dir = shared directory in
  List.filter_map (fun name -> Fs.read (Filename.concat dir name)) (Fs.entries dir)
  |> List.sort_uniq compare

type attribution = { time : float; path : string; sessions : string list }

let attribution a : Json.t =
  `Assoc
    [
      ("time", `Float a.time);
      ("path", `String a.path);
      ("sessions", `List (List.map (fun s -> `String s) a.sessions));
    ]

let record root a = append root "attribution.jsonl" (Json.to_string (attribution a))

let history root =
  let read file =
    let line s =
      match Json.of_string s with
      | Ok (`Assoc [ ("time", t); ("path", `String path); ("sessions", `List ids) ]) ->
          let sessions = List.filter_map (function `String s -> Some s | _ -> None) ids in
          let time = match t with `Int i -> Some (float i) | `Float f -> Some f | _ -> None in
          if List.length sessions <> List.length ids then None
          else Option.map (fun time -> { time; path; sessions }) time
      | _ -> None
    in
    match Fs.read file with
    | None -> []
    | Some s -> List.filter_map line (String.split_on_char '\n' s)
  in
  let path = file root "attribution.jsonl" in
  read (path ^ ".1") @ read path

let%test "the ledger survives a torn last record" =
  Lfm_testkit.with_temp_dir "ledger" @@ fun d ->
  with_base d @@ fun () ->
  let a = { time = 1.; path = "a\nb"; sessions = [ "one"; "two" ] } in
  record d a;
  append d "attribution.jsonl" "{";
  history d = [ a ]

let%test "an unwritable agent directory reports the cause once across status calls" =
  Lfm_testkit.with_temp_dir "agent-fault" @@ fun d ->
  with_base (Filename.concat d "tmp") @@ fun () ->
  let old = Atomic.exchange reported false in
  Fun.protect ~finally:(fun () -> Atomic.set reported old) @@ fun () ->
  Fs.write_atomic (dir d) "occupied";
  append d "events.jsonl" "{}";
  write d (file d "sources") "";
  match faults () with
  | [ d ] ->
      d.rule = Rule.id Base_rules.internal && Text.contains d.message ".lfm/agent" && faults () = []
  | _ -> false
