(* The one small agent state directory (C3): per site, under $XDG_STATE_HOME/lfm/, named by a
   digest of the site's real path, so it is the same from any working directory. It holds the
   source stamps, the latest verdicts, the session cursors and the event stream; nothing in it is
   needed (deleting it costs one compile). *)
open Lfm_base

(* A base set for a while (tests' throwaway state), never through the process's environment: OCaml
   cannot unset a variable, so changing one could not be undone exactly. *)
let base_for = Atomic.make None

let with_base dir f =
  let was = Atomic.exchange base_for (Some dir) in
  Fun.protect ~finally:(fun () -> Atomic.set base_for was) f

let base () =
  match Atomic.get base_for with
  | Some d -> d
  | None -> (
      match Sys.getenv_opt "XDG_STATE_HOME" with
      | Some d when d <> "" && not (Filename.is_relative d) -> d
      | _ -> (
          match Sys.getenv_opt "HOME" with
          | Some h when h <> "" -> Filename.concat h ".local/state"
          | _ -> Filename.concat (Filename.get_temp_dir_name ()) "lfm-state"))

(* State shared by every site: lfm's own folder in the base. *)
let shared name = Filename.concat (Filename.concat (base ()) "lfm") name

let root (p : Lfm_site.Discover.project) =
  match p with Standalone pg -> pg.dir | Site { root; _ } -> root

(* A project's state directory, made when first needed. *)
let dir root =
  let real = try Unix.realpath root with Unix.Unix_error _ -> root in
  let d =
    Filename.concat
      (Filename.concat (base ()) "lfm")
      (String.sub (Digest.to_hex (Digest.string real)) 0 16)
  in
  Fs.mkdir_p d;
  d

let file root name = Filename.concat (dir root) name

(* One line appended to a log in the state directory, the log rotated once it reaches 256 KB: the
   newest lines and one older file, never more. *)
let rotate_at = 256 * 1024

let append root name line =
  let f = file root name in
  (match Unix.stat f with
  | st when st.st_size >= rotate_at -> ( try Sys.rename f (f ^ ".1") with Sys_error _ -> ())
  | _ | (exception Unix.Unix_error _) -> ());
  Out_channel.with_open_gen [ Open_append; Open_creat; Open_binary ] 0o644 f (fun oc ->
      output_string oc (line ^ "\n"))

(* Files of one agent session each (claims, the sites it touched, what it saw): every hook is a fresh
   process, so the clock picks about one call in 64 to remove those older than [older_than] seconds.
   Nothing grows without bound, and no call pays for it often. *)
let sweep dir ~older_than =
  let now = Unix.gettimeofday () in
  if int_of_float (now *. 1e6) mod 64 = 0 then
    Array.iter
      (fun n ->
        let f = Filename.concat dir n in
        match Unix.stat f with
        | { st_kind = S_REG; st_mtime; _ } when now -. st_mtime > older_than -> (
            try Sys.remove f with Sys_error _ -> ())
        | _ | (exception Unix.Unix_error _) -> ())
      (try Sys.readdir dir with Sys_error _ -> [||])

(* Records are a directory of addresses, never evidence of life. *)
let directory = "devs"

let register root =
  let path = Filename.concat (shared directory) (Digest.to_hex (Digest.string root)) in
  Fs.write_atomic path root;
  fun () -> try Sys.remove path with Sys_error _ -> ()

let registered () =
  let dir = shared directory in
  List.filter_map (fun name -> Fs.read (Filename.concat dir name)) (Fs.entries dir)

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
