(* lfm agent attach | detach | status | wait (section 8): the hooks installed into the harnesses on
   this machine, removed exactly, inspected with an offline self-test of every adapter; and a wait for
   the next verdict, for harnesses without hooks. *)
open Lfm_base

(* A config lfm may not write (a harness's sandbox, a read-only home) is a result, never a crash. *)
let guarded (h : Harness.t) f =
  let refused why =
    Harness.result h.id "" false (Printf.sprintf "its config cannot be written: %s" why)
  in
  try f () with
  (* "<temporary file>: Permission denied": the reason is what matters. *)
  | Sys_error m ->
      refused
        (match String.rindex_opt m ':' with
        | Some i -> String.trim (String.sub m (i + 1) (String.length m - i - 1))
        | None -> m)
  | Unix.Unix_error (e, _, _) -> refused (Unix.error_message e)

let install h = guarded h h.install
let attach () = List.map (fun (h : Harness.t) -> (h, install h)) (Registry.active ())
let detach () = List.map (fun (h : Harness.t) -> (h, guarded h h.uninstall)) Registry.all

(* ── Inside a harness: hooked by lfm itself ── *)

type here = Hooked_before | Hooked_now | Hooked_next_session | Refused of string

let here_message (h : Harness.t) = function
  | Hooked_before -> Printf.sprintf "%s is hooked: each edit answers with what changed" h.name
  | Hooked_now -> Printf.sprintf "hooked %s: from now on each edit answers with what changed" h.name
  | Hooked_next_session ->
      Printf.sprintf
        "hooked %s from its next session on; in this one, run lfm compile after each change" h.name
  | Refused why ->
      Printf.sprintf
        "could not hook %s (%s); ask the user to run lfm agent attach once outside the sandbox, \
         and until then run lfm compile after each change"
        h.name why

(* One harness hooked if it is not yet, with what that means for the session lfm runs in. *)
let hook (h : Harness.t) =
  if h.status () then Hooked_before
  else
    let r = install h in
    if not (h.status ()) then Refused r.message
    else if h.live then Hooked_now
    else Hooked_next_session

(* LFM_NO_ATTACH=1 (install.sh's too): the user's agents are hooked by lfm agent attach alone. *)
let opted_out () = Sys.getenv_opt "LFM_NO_ATTACH" = Some "1"

(* The harnesses lfm runs inside, each hooked. *)
let hook_here ?(opted_out = opted_out ()) () =
  if opted_out then []
  else
    List.filter_map
      (fun (h : Harness.t) -> if h.detect () then Some (h, hook h) else None)
      Registry.all

(* The harnesses lfm runs inside that have no lfm hooks. *)
let unhooked () =
  if opted_out () then []
  else List.filter (fun (h : Harness.t) -> h.detect () && not (h.status ())) Registry.all

(* ── The self-test: each adapter, end to end, offline ── *)

(* Feedback is a JSON object carrying the text, nothing (or Cline's {}) for no text, and a block,
   where the harness has one, carries its reason. *)
let shapes (h : Harness.t) =
  let obj s = match Json.of_string s with Ok (`Assoc _) -> true | _ -> false in
  let out = h.render_feedback ~text:"lfm ✓ selftest · 1 ms" in
  let empty = h.render_feedback ~text:"" in
  obj out
  && Text.contains out "lfm ✓ selftest"
  && (empty = "" || empty = "{}")
  &&
  match h.render_block with
  | Some b ->
      let s = b ~reason:"selftest has 1 error" in
      obj s && Text.contains s "selftest has 1 error"
  | None -> true

(* Installs into a throwaway home holding a setting of the user's: installed, installed again with
   no change, then removed, leaving the user's setting and nothing of lfm. *)
let%fixture in_home ?(prepare = ignore) id f =
  let home =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "lfm-home-%d-%s" (Unix.getpid ()) id)
  in
  Fun.protect
    ~finally:(fun () ->
      (try Unix.chmod (Filename.concat home ".codex") 0o755 with Unix.Unix_error _ -> ());
      Fs.rm_rf home)
    (fun () ->
      Fs.rm_rf home;
      Fs.mkdir_p home;
      Harness.with_home home (fun () ->
          prepare home;
          f home))

let round_trip (h : Harness.t) =
  let home =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "lfm-selftest-%d-%s" (Unix.getpid ()) h.id)
  in
  Fun.protect
    ~finally:(fun () -> Fs.rm_rf home)
    (fun () ->
      Fs.rm_rf home;
      Harness.with_home home @@ fun () ->
      let user =
        [
          ".claude/settings.json";
          ".codex/hooks.json";
          ".gemini/settings.json";
          ".cursor/hooks.json";
        ]
      in
      List.iter (fun rel -> Harness.write_file (Filename.concat home rel) "{\"theirs\": 1}\n") user;
      Harness.write_file (Filename.concat home ".vibe/hooks.toml") "[[hooks]]\nname = \"theirs\"\n";
      let codex_config =
        "model = \"theirs\"\n\n\
         [hooks.state]\n\n\
         [hooks.state.\"elsewhere:post_tool_use:0:0\"]\n\
         trusted_hash = \"sha256:theirs\"\n"
      in
      Harness.write_file (Filename.concat home ".codex/config.toml") codex_config;
      let first = h.install () in
      let second = h.install () in
      let on = h.status () in
      let removed = h.uninstall () in
      let kept =
        List.for_all
          (fun rel ->
            match Fs.read (Filename.concat home rel) with
            | Some t -> Text.contains t "theirs"
            | None -> true)
          (user @ [ ".vibe/hooks.toml" ])
      in
      (* Codex's trust lines go with the hooks: its config is as it was, byte for byte. *)
      let config_back = Fs.read (Filename.concat home ".codex/config.toml") = Some codex_config in
      first.changed && (not second.changed) && on && removed.changed
      && (not (h.status ()))
      && kept && config_back)

let selftest (h : Harness.t) =
  (try shapes h with _ -> false) && try round_trip h with _ -> false

type status = { harness : Harness.t; on_machine : bool; hooked : bool; works : bool }

let status () =
  List.map
    (fun (h : Harness.t) ->
      { harness = h; on_machine = h.installed (); hooked = h.status (); works = selftest h })
    Registry.all

let running () =
  State.registered ()
  |> List.filter_map (fun root ->
      match Rpc.call ~timeout:0.25 root (Rpc.request Status) with
      | Some (Running s) when s.site = root -> Some s
      | _ -> None)

(* ── Waiting for the next verdict ── *)

(* Blocks until the event stream of the project at [root] gets a line, then answers it. *)
let journal ~timeout root =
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

let wait ?(timeout = infinity) root =
  let deadline = Unix.gettimeofday () +. timeout in
  match Rpc.ask ~deadline ~fallback:ignore root (Rpc.request (Check Wait)) with
  | `Answer (Report (v, _), _) -> Some (Verdict.event v)
  | `Answer (Feedback _, _) -> None
  | `Timeout -> None
  | `Unavailable _ | `Fallback () -> journal ~timeout:(deadline -. Unix.gettimeofday ()) root

(* ── Tests ── *)

let%test "every adapter passes its self-test [budget 300ms: six adapters, in throwaway homes]" =
  List.for_all selftest Registry.all

let%test
    "a harness lfm runs inside is hooked once: live ones from the next tool, Codex from its next \
     session, and a config it may not write is refused, not raised [budget 300ms: throwaway homes]"
    =
  let get id = Option.get (Registry.find id) in
  let claude =
    in_home "claude" (fun _ ->
        let first = hook (get "claude") in
        (first, hook (get "claude")))
  in
  let codex = in_home "codex" (fun _ -> hook (get "codex")) in
  let refused =
    in_home "sandbox"
      ~prepare:(fun home ->
        Fs.mkdir_p (Filename.concat home ".codex");
        Unix.chmod (Filename.concat home ".codex") 0o555)
      (fun _ -> hook (get "codex"))
  in
  claude = (Hooked_now, Hooked_before)
  && codex = Hooked_next_session
  && match refused with Refused why -> Text.contains why "cannot be written" | _ -> false

let%test "a post-only install acquires the pre-tool hook without losing the user's hooks" =
  in_home "upgrade" @@ fun home ->
  let file = Filename.concat home ".claude/settings.json" in
  Harness.write_file file
    {|{"theirs":true,"hooks":{"PostToolUse":[{"hooks":[{"command":"lfm agent hook # lfm-agent","type":"command"}]}]}}|};
  let h = Option.get (Registry.find "claude") in
  (not (h.status ()))
  && hook h = Hooked_now
  && hook h = Hooked_before
  &&
  let config = Fs.read_exn file in
  Text.contains config "PreToolUse" && Text.contains config " --pre "
  && Text.contains config "theirs"

let%test "opted out, no harness is hooked and no config is written" =
  in_home "optout" (fun home -> hook_here ~opted_out:true () = [] && Fs.entries home = [])
