(* The one small agent state directory (C3): per site, under $XDG_STATE_HOME/lfm/, named by a
   digest of the site's real path, so it is the same from any working directory. It holds the
   source stamps, the latest verdicts, the session cursors and the event stream; nothing in it is
   needed (deleting it costs one compile). *)
open Lfm_base

let base () =
  match Sys.getenv_opt "XDG_STATE_HOME" with
  | Some d when d <> "" && not (Filename.is_relative d) -> d
  | _ -> (
      match Sys.getenv_opt "HOME" with
      | Some h when h <> "" -> Filename.concat h ".local/state"
      | _ -> Filename.concat (Filename.get_temp_dir_name ()) "lfm-state")

(* State shared by every site: lfm's own folder in the base. *)
let shared name = Filename.concat (Filename.concat (base ()) "lfm") name

let root (p : Lfm_site.Discover.project) =
  match p with Standalone pg -> pg.dir | Site { root; _ } -> root

(* A project's state directory, made when first needed. *)
let dir root =
  let real = try Unix.realpath root with Unix.Unix_error _ -> root in
  let d =
    Filename.concat (Filename.concat (base ()) "lfm") (String.sub (Digest.to_hex (Digest.string real)) 0 16)
  in
  Fs.mkdir_p d;
  d
[@@ocamlformat "disable"]

let file root name = Filename.concat (dir root) name
