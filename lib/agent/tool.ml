open Lfm_base

let field path (j : Json.t) =
  List.fold_left
    (fun acc k -> match acc with Some (`Assoc l) -> List.assoc_opt k l | _ -> None)
    (Some j) path

let str path j = match field path j with Some (`String s) when s <> "" -> Some s | _ -> None

let cwd j =
  match str [ "cwd" ] j with
  | Some d -> d
  | None -> (
      (* Cursor's CLI says workspace_roots, its editor workspaceRoots. *)
      match List.find_map (fun k -> field [ k ] j) [ "workspace_roots"; "workspaceRoots" ] with
      | Some (`List (`String d :: _)) -> d
      | _ -> Sys.getcwd ())

let session j =
  match
    List.find_map
      (fun k -> str [ k ] j)
      [ "session_id"; "conversation_id"; "taskId"; "thread_id"; "sessionId"; "conversationId" ]
  with
  | Some s -> s
  | None -> "anonymous-" ^ Digest.to_hex (Digest.string (Fs.absolute (cwd j)))

let lease harness session = harness ^ "-" ^ Digest.to_hex (Digest.string session)

let environment () =
  List.find_map
    (fun (h, k) -> Option.map (lease h) (Sys.getenv_opt k))
    [
      ("cursor", "CURSOR_CONVERSATION_ID");
      ("claude", "CLAUDE_SESSION_ID");
      ("codex", "CODEX_THREAD_ID");
      ("vibe", "VIBE_SESSION_ID");
      ("gemini", "GEMINI_SESSION_ID");
    ]

let call j =
  List.find_map
    (fun k -> str [ k ] j)
    [ "tool_use_id"; "tool_call_id"; "toolCallId"; "call_id"; "toolUseId" ]
  |> Option.value ~default:""

external buffered : unit -> string option = "lfm_hook_buffer"
external route : string -> string = "lfm_route"

let input () =
  match buffered () with
  | Some s -> s
  | None -> (
      if Unix.isatty Unix.stdin then "" else try In_channel.input_all stdin with Sys_error _ -> "")

let compile = function
  | `String s -> (
      match String.split_on_char ' ' (Text.squash s) with
      | cmd :: "compile" :: _ ->
          Filename.basename cmd = "lfm"
          || Filename.basename cmd = Filename.basename Sys.executable_name
      | _ -> false)
  | _ -> false

let targets input =
  let strings = List.filter_map (function `String s -> Some s | _ -> None) in
  match Json.of_string (route input) with
  | Ok (`List [ `List files; `List sites; cmd ]) -> (strings files, strings sites, compile cmd)
  | _ -> ([], [], false)

let root_of dir =
  let _, sites, _ = targets (Json.to_string (`Assoc [ ("cwd", `String dir) ])) in
  List.nth_opt sites 0

let lifecycle json =
  match
    List.find_map
      (fun k -> str [ k ] json)
      [ "hook_event_name"; "hookEventName"; "event_name"; "event" ]
  with
  | Some ("PreToolUse" | "preToolUse" | "BeforeTool" | "before_tool") -> `Pre
  | _ when field [ "preToolUse" ] json <> None -> `Pre
  | Some ("SessionStart" | "sessionStart" | "TaskStart" | "TaskResume") -> `Start
  | Some ("SessionEnd" | "sessionEnd" | "TaskCancel" | "TaskComplete") -> `End
  | _ when field [ "taskStart" ] json <> None || field [ "taskResume" ] json <> None -> `Start
  | _ when field [ "taskComplete" ] json <> None || field [ "taskCancel" ] json <> None -> `End
  | _ -> `Tool

let%test "Codex patches name all files and anonymous sessions are local to the working folder" =
  let input cwd =
    `Assoc
      [
        ("cwd", `String cwd);
        ("tool_name", `String "apply_patch");
        ( "tool_input",
          `Assoc [ ("input", `String "*** Update File: a\n*** Delete File: b\n*** Add File: c") ] );
      ]
  in
  let files j =
    let f, _, _ = targets (Json.to_string j) in
    f
  in
  let printed j =
    let _, _, p = targets (Json.to_string j) in
    p
  in
  files (input "/project") = [ "/project/a"; "/project/b"; "/project/c" ]
  && session (input "/project") <> session (input "/other")
  && printed (`Assoc [ ("tool_input", `Assoc [ ("command", `String "lfm compile --json") ]) ])
  && not (printed (`Assoc [ ("tool_input", `Assoc [ ("command", `String "echo lfm compile") ]) ]))
