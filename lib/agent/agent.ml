(* lfm agent attach | detach | status | wait (section 8): the hooks installed into the harnesses on
   this machine, removed exactly, inspected with an offline self-test of every adapter; and a wait for
   the next verdict, for harnesses without hooks. *)
open Lfm_base

let attach () = List.map (fun (h : Harness.t) -> (h, h.install ())) (Registry.active ())
let detach () = List.map (fun (h : Harness.t) -> (h, h.uninstall ())) Registry.all

(* ── The self-test: each adapter, end to end, offline ── *)

(* Feedback is a JSON object carrying the text, nothing (or Cline's {}) for no text, and a block,
   where the harness has one, carries its reason. *)
let shapes (h : Harness.t) =
  let obj s = match Json.of_string s with Ok (`Assoc _) -> true | _ -> false in
  let out = h.render_feedback ~text:"lfm ✓ selftest · 1 ms" in
  let empty = h.render_feedback ~text:"" in
  obj out && Text.contains out "lfm ✓ selftest"
  && (empty = "" || empty = "{}")
  && match h.render_block with
     | Some b -> let s = b ~reason:"selftest has 1 error" in obj s && Text.contains s "selftest has 1 error"
     | None -> true
[@@ocamlformat "disable"]

(* Installs into a throwaway home holding a setting of the user's: installed, installed again with
   no change, then removed, leaving the user's setting and nothing of lfm. *)
let round_trip (h : Harness.t) =
  let home = Filename.concat (Filename.get_temp_dir_name ()) (Printf.sprintf "lfm-selftest-%d-%s" (Unix.getpid ()) h.id) in
  let old = Sys.getenv_opt "HOME" in
  Fun.protect
    ~finally:(fun () ->
      (match old with Some v -> Unix.putenv "HOME" v | None -> ());
      Fs.rm_rf home)
    (fun () ->
      Fs.rm_rf home;
      Unix.putenv "HOME" home;
      let user = [ ".claude/settings.json"; ".codex/hooks.json"; ".gemini/settings.json"; ".cursor/hooks.json" ] in
      List.iter (fun rel -> Harness.write_file (Filename.concat home rel) "{\"theirs\": 1}\n") user;
      Harness.write_file (Filename.concat home ".vibe/hooks.toml") "[[hooks]]\nname = \"theirs\"\n";
      let codex_config =
        "model = \"theirs\"\n\n[hooks.state]\n\n[hooks.state.\"elsewhere:post_tool_use:0:0\"]\ntrusted_hash = \"sha256:theirs\"\n"
      in
      Harness.write_file (Filename.concat home ".codex/config.toml") codex_config;
      let first = h.install () in
      let second = h.install () in
      let on = h.status () in
      let removed = h.uninstall () in
      let kept =
        List.for_all (fun rel -> match Fs.read (Filename.concat home rel) with Some t -> Text.contains t "theirs" | None -> true) (user @ [ ".vibe/hooks.toml" ])
      in
      (* Codex's trust lines go with the hooks: its config is as it was, byte for byte. *)
      let config_back = Fs.read (Filename.concat home ".codex/config.toml") = Some codex_config in
      first.changed && (not second.changed) && on && removed.changed && (not (h.status ())) && kept && config_back)
[@@ocamlformat "disable"]

let selftest (h : Harness.t) =
  (try shapes h with _ -> false) && try round_trip h with _ -> false

type status = { harness : Harness.t; on_machine : bool; hooked : bool; works : bool }

let status () =
  List.map
    (fun (h : Harness.t) ->
      { harness = h; on_machine = h.installed (); hooked = h.status (); works = selftest h })
    Registry.all

(* ── Waiting for the next verdict ── *)

(* Blocks until the event stream of the project at [root] gets a line, then answers it. *)
let wait ?(timeout = infinity) root =
  let file = Verdict.events root in
  let size () = match Unix.stat file with st -> st.st_size | exception Unix.Unix_error _ -> 0 in
  let start = size () and t0 = Unix.gettimeofday () in
  let rec poll () =
    if size () <> start then
      match Fs.read file with
      | Some text ->
          let lines = List.filter (( <> ) "") (String.split_on_char '\n' text) in
          Option.bind
            (List.nth_opt lines (List.length lines - 1))
            (fun l -> Result.to_option (Json.of_string l))
      | None -> None
    else if Unix.gettimeofday () -. t0 > timeout then None
    else (
      Unix.sleepf 0.05;
      poll ())
  in
  poll ()

(* ── Tests ── *)

let%test "every adapter passes its self-test [budget 300ms: six adapters, in throwaway homes]" =
  List.for_all selftest Registry.all
