(* The harness adapters (section 8): Claude Code, Codex, Gemini, Cline, Cursor and Mistral Vibe.
   Adding a harness is adding its value to [all]. The hook runs after every edit tool and after shell
   commands, since agents write files with sed, scripts and image tools; an unchanged digest is
   silent. Claude Code and Codex also get the gate at the end of a turn. *)
open Harness

(* ── Claude Code: ~/.claude/settings.json ── *)

let claude =
  let path () = in_home ".claude/settings.json" in
  {
    id = "claude";
    name = "Claude Code";
    detect =
      (fun () ->
        List.exists (fun v -> getenv v <> None) [ "CLAUDECODE"; "CLAUDE_CODE_ENTRYPOINT"; "CLAUDE_SESSION_ID" ]);
    installed = (fun () -> Sys.file_exists (in_home ".claude"));
    live = true;
    install =
      (fun () ->
        install_json ~harness_id:"claude" ~path:(path ())
          [ ("PostToolUse", Some "Edit|Write|MultiEdit|NotebookEdit|Bash", command ~harness_id:"claude" ());
            ("Stop", None, command ~stop:true ~harness_id:"claude" ()) ]);
    uninstall = (fun () -> uninstall_json ~harness_id:"claude" ~path:(path ()));
    status = (fun () -> has_marker (path ()));
    render_feedback = render_camel ~event:"PostToolUse";
    render_block = Some render_stop_block;
  }
[@@ocamlformat "disable"]

(* ── Codex: ~/.codex/hooks.json, each command hook trusted by its hash in config.toml ── *)

module Codex = struct
  let hooks () = in_home ".codex/hooks.json"
  let config () = in_home ".codex/config.toml"
  let matcher = "^Edit$|^Write$|^apply_patch$|^shell$|^exec_command$|^Bash$"

  (* Codex trusts a command hook by the SHA-256 of its entry as Codex serialises it, with the event's
     snake_case name; verified against a hash Codex wrote itself. *)
  let identity ?(status = status_message) ?(timeout = timeout) ~event ~matcher ~command () =
    "{\"event_name\":" ^ json_string event ^ ",\"hooks\":[{\"async\":false,\"command\":"
    ^ json_string command ^ ",\"statusMessage\":" ^ json_string status
    ^ ",\"timeout\":" ^ string_of_int timeout ^ ",\"type\":\"command\"}]"
    ^ (match matcher with Some m -> ",\"matcher\":" ^ json_string m | None -> "")
    ^ "}"

  let hash ~event ~matcher ~command =
    "sha256:" ^ Digestif.SHA256.(to_hex (digest_string (identity ~event ~matcher ~command ())))

  (* Codex keys a hook's trust by its place: the group's index in the event's list, the handler's in
     the group (ours is always the group's only handler). *)
  let table ~event ~group = Printf.sprintf "[hooks.state.\"%s:%s:%d:0\"]" (hooks ()) event group

  (* Where our entry sits in hooks.json's list for this event. *)
  let group ~event_key =
    match Option.map Lfm_base.Json.of_string (read_file (hooks ())) with
    | Some (Ok (`Assoc l)) -> (
        match List.assoc_opt "hooks" l with
        | Some (`Assoc h) -> (
            match List.assoc_opt event_key h with
            | Some (`List entries) ->
                let rec find i = function
                  | [] -> None
                  | e :: rest -> if contains (Lfm_base.Json.to_string e) marker then Some i else find (i + 1) rest
                in
                find 0 entries
            | _ -> None)
        | _ -> None)
    | _ -> None

  (* [trusted_hash = h] under [table] in a TOML text, the table appended when missing. *)
  let upsert text ~table ~hash =
    let line = "trusted_hash = " ^ json_string hash in
    match Lfm_base.Text.find text table with
    | None ->
        let prefix = if String.trim text = "" || String.ends_with ~suffix:"\n" text then text else text ^ "\n" in
        prefix ^ "\n" ^ table ^ "\n" ^ line ^ "\n"
    | Some start ->
        let eol i = match String.index_from_opt text i '\n' with Some j -> j | None -> String.length text in
        let body = min (String.length text) (eol start + 1) in
        let next = match Lfm_base.Text.find ~from:body text "\n[" with Some j -> j + 1 | None -> String.length text in
        (match Lfm_base.Text.find ~from:body text "trusted_hash" with
        | Some k when k < next -> String.sub text 0 k ^ line ^ String.sub text (eol k) (String.length text - eol k)
        | _ -> String.sub text 0 body ^ line ^ "\n" ^ String.sub text body (String.length text - body))

  (* The trust tables holding one of these hashes, removed: detaching leaves what was there. A
     table runs from its [header] line to the next header; the blank line before it goes with it. *)
  let untrust hashes =
    match read_file (config ()) with
    | None -> ()
    | Some text ->
        let lines = String.split_on_char '\n' text in
        let rec tables acc cur = function
          | [] -> List.rev (List.rev cur :: acc)
          | l :: rest when String.length l > 0 && l.[0] = '[' -> tables (List.rev cur :: acc) [ l ] rest
          | l :: rest -> tables acc (l :: cur) rest
        in
        let ours = function
          | h :: body ->
              Lfm_base.Text.contains h "[hooks.state."
              && List.exists (fun l -> List.exists (Lfm_base.Text.contains l) hashes) body
          | [] -> false
        in
        let ts = tables [] [] lines in
        (* The blank line that sets a removed table apart ends the table before it. *)
        let rec drop = function
          | prev :: t :: rest when ours t ->
              let prev = match List.rev prev with "" :: r -> List.rev r | _ -> prev in
              drop (prev :: rest)
          | [ t ] when ours t -> []
          | t :: rest -> t :: drop rest
          | [] -> []
        in
        let ts = match ts with t :: _ when ours t -> drop ([] :: ts) | _ -> drop ts in
        let next = String.concat "\n" (List.concat ts) in
        (* The file's last line break stays, whichever table held it. *)
        let next =
          if String.ends_with ~suffix:"\n" text && not (String.ends_with ~suffix:"\n" next) then next ^ "\n"
          else next
        in
        if next <> text then write_file (config ()) next

  let trust ~event ~event_key ~matcher ~command =
    match group ~event_key with
    | None -> ()
    | Some group ->
        let old = Option.value (read_file (config ())) ~default:"" in
        let next = upsert old ~table:(table ~event ~group) ~hash:(hash ~event ~matcher ~command) in
        if next <> old then write_file (config ()) next
end
[@@ocamlformat "disable"]

let codex =
  {
    id = "codex";
    name = "Codex";
    detect = (fun () -> getenv "CODEX_THREAD_ID" <> None || getenv "CODEX_CI" <> None);
    installed = (fun () -> Sys.file_exists (in_home ".codex"));
    live = false;
    install =
      (fun () ->
        let post = command ~harness_id:"codex" () and stop = command ~stop:true ~harness_id:"codex" () in
        let r =
          install_json ~harness_id:"codex" ~path:(Codex.hooks ())
            [ ("PostToolUse", Some Codex.matcher, post); ("Stop", None, stop) ]
        in
        Codex.trust ~event:"post_tool_use" ~event_key:"PostToolUse" ~matcher:(Some Codex.matcher) ~command:post;
        Codex.trust ~event:"stop" ~event_key:"Stop" ~matcher:None ~command:stop;
        r);
    uninstall =
      (fun () ->
        Codex.untrust
          [ Codex.hash ~event:"post_tool_use" ~matcher:(Some Codex.matcher) ~command:(command ~harness_id:"codex" ());
            Codex.hash ~event:"stop" ~matcher:None ~command:(command ~stop:true ~harness_id:"codex" ()) ];
        uninstall_json ~harness_id:"codex" ~path:(Codex.hooks ()));
    status = (fun () -> has_marker (Codex.hooks ()));
    render_feedback = render_camel ~event:"PostToolUse";
    render_block = Some render_stop_block;
  }
[@@ocamlformat "disable"]

(* ── Gemini: ~/.gemini/settings.json, AfterTool, timeouts in milliseconds ── *)

let gemini =
  let path () = in_home ".gemini/settings.json" in
  {
    id = "gemini";
    name = "Gemini CLI";
    detect = (fun () -> getenv "GEMINI_CLI" <> None || getenv "GEMINI_CLI_VERSION" <> None);
    installed = (fun () -> Sys.file_exists (in_home ".gemini"));
    live = false;
    install =
      (fun () ->
        install_json ~timeout:(timeout * 1000) ~harness_id:"gemini" ~path:(path ())
          [ ("AfterTool", Some "write_file|replace|run_shell_command", command ~harness_id:"gemini" ()) ]);
    uninstall = (fun () -> uninstall_json ~harness_id:"gemini" ~path:(path ()));
    status = (fun () -> has_marker (path ()));
    render_feedback = render_camel ~event:"AfterTool";
    render_block = None;
  }
[@@ocamlformat "disable"]

(* ── Cline: an executable PostToolUse script in ~/Documents/Cline/Hooks/, after every tool ── *)

let cline =
  let path () = in_home "Documents/Cline/Hooks/PostToolUse" in
  {
    id = "cline";
    name = "Cline";
    detect = (fun () -> getenv "CLINE" <> None || getenv "CLINE_ACTIVE" <> None);
    installed = (fun () -> Sys.file_exists (in_home "Documents/Cline") || Sys.file_exists (in_home ".cline"));
    live = false;
    install = (fun () -> install_script ~harness_id:"cline" ~path:(path ()) ~command:(command ~harness_id:"cline" ()));
    uninstall = (fun () -> uninstall_script ~harness_id:"cline" ~path:(path ()));
    status = (fun () -> has_marker (path ()));
    render_feedback = render_cline;
    render_block = None;
  }
[@@ocamlformat "disable"]

(* ── Cursor: ~/.cursor/hooks.json, postToolUse on writes, deletes and shell, and stop ── *)

let cursor =
  let path () = in_home ".cursor/hooks.json" in
  {
    id = "cursor";
    name = "Cursor";
    (* The editor's agent and the CLI's (CURSOR_AGENT, CURSOR_CONVERSATION_ID) both say so. *)
    detect =
      (fun () ->
        List.exists (fun v -> getenv v <> None) [ "CURSOR_AGENT"; "CURSOR_CONVERSATION_ID"; "CURSOR_TRACE_ID" ]);
    installed = (fun () -> Sys.file_exists (in_home ".cursor"));
    live = false;
    install =
      (fun () ->
        install_cursor ~harness_id:"cursor" ~path:(path ())
          [ ("postToolUse", Some "Write|Delete|Shell", command ~harness_id:"cursor" ());
            ("stop", None, command ~stop:true ~harness_id:"cursor" ()) ]);
    uninstall = (fun () -> uninstall_json ~harness_id:"cursor" ~path:(path ()));
    status = (fun () -> has_marker (path ()));
    render_feedback = render_cursor;
    render_block = Some render_cursor_block;
  }
[@@ocamlformat "disable"]

(* ── Mistral Vibe: a flat [[hooks]] TOML array in ~/.vibe/hooks.toml, behind an experimental flag ── *)

module Vibe = struct
  let hooks () = in_home ".vibe/hooks.toml"

  let trim_end s =
    let n = ref (String.length s) in
    while !n > 0 && Lfm_base.Text.is_space s.[!n - 1] do decr n done;
    String.sub s 0 !n
  let config () = in_home ".vibe/config.toml"

  let block ~command =
    Printf.sprintf
      "[[hooks]]\nname = \"lfm\"\ntype = \"after_tool\"\nmatch = %s\ncommand = %s\ntimeout = %d.0\ndescription = %s\n"
      (json_string "re:^(edit|write_file|bash)$") (json_string command) timeout (json_string status_message)

  (* Every [[hooks]] block that holds our marker removed, the others kept. *)
  let rec strip text =
    match Lfm_base.Text.find text marker with
    | None -> (text, false)
    | Some m ->
        let rec last_before i best =
          match Lfm_base.Text.find ~from:i text "[[hooks]]" with
          | Some j when j < m -> last_before (j + 1) j
          | _ -> best
        in
        let start = last_before 0 0 in
        let stop = match Lfm_base.Text.find ~from:(start + 9) text "[[hooks]]" with Some j -> j | None -> String.length text in
        (fst (strip (String.sub text 0 start ^ String.sub text stop (String.length text - stop))), true)

  (* TOML keys come before any table: the flag is set where it is, or put first. *)
  let enable text =
    let key = "enable_experimental_hooks" in
    match Lfm_base.Text.find text key with
    | Some i ->
        let ls = match String.rindex_from_opt text (max 0 (i - 1)) '\n' with Some j when i > 0 -> j + 1 | _ -> 0 in
        let le = match String.index_from_opt text i '\n' with Some j -> j | None -> String.length text in
        String.sub text 0 ls ^ key ^ " = true" ^ String.sub text le (String.length text - le)
    | None -> key ^ " = true\n" ^ text

  let install () =
    let path = hooks () in
    let old = Option.value (read_file path) ~default:"" in
    (* The user's hooks without trailing blank lines, one blank line, ours: the same every time. *)
    let kept = trim_end (fst (strip old)) in
    let next = (if kept = "" then "" else kept ^ "\n\n") ^ block ~command:(command ~harness_id:"vibe" ()) in
    if next <> old then write_file path next;
    let c = Option.value (read_file (config ())) ~default:"" in
    let c' = enable c in
    if c' <> c then write_file (config ()) c';
    result "vibe" path (next <> old) (if next <> old then "hook installed; other hooks kept" else "hook already installed")

  let uninstall () =
    let path = hooks () in
    match read_file path with
    | None -> result "vibe" path false "no config"
    | Some text -> (
        match strip text with
        | _, false -> result "vibe" path false "no lfm hook"
        | next, true ->
            let next = trim_end next in
            write_file path (if next = "" then "" else next ^ "\n");
            result "vibe" path true "lfm hook removed; other hooks kept")
end
[@@ocamlformat "disable"]

let vibe =
  {
    id = "vibe";
    name = "Mistral Vibe";
    detect = (fun () -> getenv "VIBE_SESSION_ID" <> None || getenv "MISTRAL_VIBE" <> None);
    installed = (fun () -> Sys.file_exists (in_home ".vibe"));
    live = false;
    install = Vibe.install;
    uninstall = Vibe.uninstall;
    status = (fun () -> has_marker (Vibe.hooks ()));
    render_feedback =
      (fun ~text ->
        if String.trim text = "" then ""
        else
          Printf.sprintf {|{"hook_specific_output":{"additional_context":%s}}|} (json_string text));
    render_block = None;
  }

let all = [ claude; codex; gemini; cline; cursor; vibe ]
let find id = List.find_opt (fun h -> h.id = id) all

(* The harnesses to attach: the one we run inside, else every one on this machine. *)
let active () =
  match List.filter (fun h -> h.detect ()) all with
  | [] -> List.filter (fun h -> h.installed ()) all
  | l -> l

(* ── Tests ── *)

let%test "Codex's trust hash is the one Codex computes (pinned to a hash Codex wrote)" =
  let command =
    "'/Users/fox/projects/github.com/Anonyfox/fennec/_build/default/cli/fennec.exe' agent hook \
     --harness codex # fennec-fastlane"
  in
  Digestif.SHA256.(
    to_hex
      (digest_string
         (Codex.identity ~status:"Fennec feedback..." ~timeout:15 ~event:"post_tool_use"
            ~matcher:(Some "^Edit$|^Write$|^apply_patch$") ~command ())))
  = "00358fbb92ba9c574788608bddb0ce233e2baad1b2423686824845f1bdab1e5a"
  && not
       (Lfm_base.Text.contains
          (Codex.identity ~event:"stop" ~matcher:None ~command:"x" ())
          "matcher")
