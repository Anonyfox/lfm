(* The harness adapters (section 8): Claude Code, Codex, Gemini, Cline, Cursor and Mistral Vibe.
   Adding a harness is adding its value to [all]. The hook runs after every edit tool and after shell
   commands, since agents write files with sed, scripts and image tools; an unchanged digest is
   silent. Claude Code and Codex also get the gate at the end of a turn. *)
open Harness

(* ── Claude Code: ~/.claude/settings.json ── *)

let claude =
  json_adapter ~id:"claude" ~name:"Claude Code"
    ~shape:(Nested { timeout })
    ~env:[ "CLAUDECODE"; "CLAUDE_CODE_ENTRYPOINT"; "CLAUDE_SESSION_ID" ]
    ~config:".claude/settings.json" ~live:true
    ~events:
      [
        after "SessionStart";
        after "SessionEnd";
        after ~matcher:"Edit|Write|MultiEdit|NotebookEdit|Bash" "PreToolUse";
        after ~matcher:"Edit|Write|MultiEdit|NotebookEdit|Bash" "PostToolUse";
        at_stop "Stop";
      ]
    ~render_feedback:(render_camel ~event:"PostToolUse")
    ~render_block:render_stop_block ()

(* ── Codex: ~/.codex/hooks.json, each command hook trusted by its hash in config.toml ── *)

module Codex = struct
  let file = ".codex/hooks.json"
  let hooks () = in_home file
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

  (* Codex names an event in snake case for its trust: PostToolUse is post_tool_use. *)
  let snake s =
    let b = Buffer.create (String.length s + 4) in
    String.iteri
      (fun i c ->
        if c >= 'A' && c <= 'Z' then (
          if i > 0 then Buffer.add_char b '_';
          Buffer.add_char b (Char.lowercase_ascii c))
        else Buffer.add_char b c)
      s;
    Buffer.contents b

  let trust entries =
    List.iter
      (fun ((e : event), command) ->
        match group ~event_key:e.on with
        | None -> ()
        | Some group ->
            let event = snake e.on in
            let old = Option.value (read_file (config ())) ~default:"" in
            let next = upsert old ~table:(table ~event ~group) ~hash:(hash ~event ~matcher:e.matcher ~command) in
            if next <> old then write_file (config ()) next)
      entries

  let untrust_entries entries =
    untrust (List.map (fun ((e : event), command) -> hash ~event:(snake e.on) ~matcher:e.matcher ~command) entries)
end
[@@ocamlformat "disable"]

let codex =
  json_adapter ~id:"codex" ~name:"Codex" ~shape:(Nested { timeout }) ~env:[ "CODEX_THREAD_ID"; "CODEX_CI" ]
    ~config:Codex.file ~live:false
    ~events:[ after ~matcher:Codex.matcher "PreToolUse"; after ~matcher:Codex.matcher "PostToolUse"; at_stop "Stop" ]
    ~trust:Codex.trust ~untrust:Codex.untrust_entries
    ~render_feedback:(render_camel ~event:"PostToolUse") ~render_block:render_stop_block ()
[@@ocamlformat "disable"]

(* ── Gemini: ~/.gemini/settings.json, AfterTool, timeouts in milliseconds ── *)

let gemini =
  json_adapter ~id:"gemini" ~name:"Gemini CLI"
    ~shape:(Nested { timeout = timeout * 1000 })
    ~env:[ "GEMINI_CLI"; "GEMINI_CLI_VERSION" ]
    ~config:".gemini/settings.json" ~live:false
    ~events:
      [
        after "SessionStart";
        after "SessionEnd";
        after ~matcher:"write_file|replace|run_shell_command" "BeforeTool";
        after ~matcher:"write_file|replace|run_shell_command" "AfterTool";
      ]
    ~render_feedback:(render_camel ~event:"AfterTool") ()

(* Cline identifies a session by taskId. A resumed task opens it again. *)
let cline =
  let scripts apply ~harness_id ~path =
    let main = apply ~harness_id ~path in
    List.fold_left
      (fun r name ->
        let path = Filename.concat (Filename.dirname path) name in
        let extra = apply ~harness_id ~path in
        if extra.changed && not r.changed then extra else r)
      main
      [ "PreToolUse"; "TaskStart"; "TaskResume"; "TaskCancel"; "TaskComplete" ]
  in
  adapter ~id:"cline" ~name:"Cline" ~env:[ "CLINE"; "CLINE_ACTIVE" ]
    ~config:"Documents/Cline/Hooks/PostToolUse" ~dirs:[ "Documents/Cline"; ".cline" ] ~live:false
    ~install:
      (scripts (fun ~harness_id ~path ->
           install_script ~harness_id ~path
             ~command:(command ~pre:(Filename.basename path = "PreToolUse") ~harness_id ())))
    ~uninstall:(scripts uninstall_script) ~render_feedback:render_cline ()

(* ── Cursor: ~/.cursor/hooks.json, postToolUse on writes, deletes and shell, and stop ── *)

(* The editor's agent and the CLI's (CURSOR_AGENT, CURSOR_CONVERSATION_ID) both say so. *)
let cursor =
  json_adapter ~id:"cursor" ~name:"Cursor" ~shape:Flat
    ~env:[ "CURSOR_AGENT"; "CURSOR_CONVERSATION_ID"; "CURSOR_TRACE_ID" ]
    ~config:".cursor/hooks.json" ~live:false
    ~events:
      [
        after "sessionStart";
        after "sessionEnd";
        after ~matcher:"Write|Delete|Shell" "preToolUse";
        after ~matcher:"Write|Delete|Shell" "postToolUse";
        at_stop "stop";
      ]
    ~render_feedback:render_cursor ~render_block:render_cursor_block ()

(* ── Mistral Vibe: a flat [[hooks]] TOML array in ~/.vibe/hooks.toml, behind an experimental flag ── *)

module Vibe = struct
  let file = ".vibe/hooks.toml"

  let trim_end s =
    let n = ref (String.length s) in
    while !n > 0 && Lfm_base.Text.is_space s.[!n - 1] do decr n done;
    String.sub s 0 !n
  let config () = in_home ".vibe/config.toml"

  let block event ~command =
    Printf.sprintf
      "[[hooks]]\nname = \"lfm\"\ntype = %s\nmatch = %s\ncommand = %s\ntimeout = %d.0\ndescription = %s\n"
      (json_string event) (json_string "re:^(edit|write_file|bash)$") (json_string command) timeout (json_string status_message)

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

  let install ~harness_id ~path =
    let old = Option.value (read_file path) ~default:"" in
    (* The user's hooks without trailing blank lines, one blank line, ours: the same every time. *)
    let kept = trim_end (fst (strip old)) in
    let next = (if kept = "" then "" else kept ^ "\n\n") ^ block "before_tool" ~command:(command ~pre:true ~harness_id ()) ^ block "after_tool" ~command:(command ~harness_id ()) in
    if next <> old then write_file path next;
    let c = Option.value (read_file (config ())) ~default:"" in
    let c' = enable c in
    if c' <> c then write_file (config ()) c';
    result harness_id path (next <> old) (if next <> old then "hook installed; other hooks kept" else "hook already installed")

  let uninstall ~harness_id ~path =
    match read_file path with
    | None -> result harness_id path false "no config"
    | Some text -> (
        match strip text with
        | _, false -> result harness_id path false "no lfm hook"
        | next, true ->
            let next = trim_end next in
            write_file path (if next = "" then "" else next ^ "\n");
            result harness_id path true "lfm hook removed; other hooks kept")
end
[@@ocamlformat "disable"]

let vibe =
  adapter ~id:"vibe" ~name:"Mistral Vibe"
    ~env:[ "VIBE_SESSION_ID"; "MISTRAL_VIBE" ]
    ~config:Vibe.file ~live:false ~install:Vibe.install ~uninstall:Vibe.uninstall
    ~render_feedback:(fun ~text ->
      if String.trim text = "" then ""
      else Printf.sprintf {|{"hook_specific_output":{"additional_context":%s}}|} (json_string text))
    ()

let all = [ claude; codex; gemini; cline; cursor; vibe ]
let find id = List.find_opt (fun h -> h.id = id) all

(* The harnesses to attach: the one we run inside, else every one on this machine. *)
let active () =
  match List.filter (fun h -> h.detect ()) all with
  | [] -> List.filter (fun h -> h.installed ()) all
  | l -> l

(* ── Tests ── *)

let%test "Codex names our events in snake case" =
  Codex.snake "PostToolUse" = "post_tool_use" && Codex.snake "Stop" = "stop"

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

let%test "no test sees an agent harness: the root dune blanks every variable that detects one" =
  List.for_all (fun (h : Harness.t) -> not (h.detect ())) all
