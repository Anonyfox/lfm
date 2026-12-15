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

let files j =
  let names = ref [] in
  let add file = names := file :: !names in
  let paths =
    [
      [ "tool_input" ];
      [ "toolInput" ];
      [ "postToolUse"; "parameters" ];
      [ "preToolUse"; "parameters" ];
      [ "tool_args" ];
      [];
    ]
  in
  let item = function
    | `String f -> add f
    | `Assoc l ->
        List.iter
          (fun k -> match List.assoc_opt k l with Some (`String f) -> add f | _ -> ())
          [ "file_path"; "filePath"; "path"; "absolute_path"; "notebook_path" ]
    | _ -> ()
  in
  List.iter
    (fun path ->
      match field path j with
      | Some (`Assoc l as obj) ->
          item obj;
          List.iter
            (fun key ->
              match List.assoc_opt key l with Some (`List xs) -> List.iter item xs | _ -> ())
            [ "files"; "edits"; "file_paths" ]
      | _ -> ())
    paths;
  (match (str [ "tool_name" ] j, str [ "tool_input"; "input" ] j) with
  | Some "apply_patch", Some patch ->
      String.split_on_char '\n' patch
      |> List.iter (fun line ->
          List.iter
            (fun prefix ->
              if String.starts_with ~prefix line then
                add
                  (String.trim
                     (String.sub line (String.length prefix)
                        (String.length line - String.length prefix))))
            [ "*** Update File: "; "*** Add File: "; "*** Delete File: "; "*** Move to: " ])
  | _ -> ());
  let cwd = cwd j in
  List.filter (( <> ) "") !names |> List.map (Fs.absolute ~cwd) |> List.sort_uniq compare

let printed j =
  match
    List.find_map
      (fun k -> str k j)
      [
        [ "tool_input"; "command" ];
        [ "tool_input"; "cmd" ];
        [ "tool_args"; "command" ];
        [ "command" ];
      ]
  with
  | Some s -> (
      match String.split_on_char ' ' (Text.squash s) with
      | cmd :: "compile" :: _ ->
          Filename.basename cmd = "lfm"
          || Filename.basename cmd = Filename.basename Sys.executable_name
      | _ -> false)
  | None -> false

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
  files (input "/project") = [ "/project/a"; "/project/b"; "/project/c" ]
  && session (input "/project") <> session (input "/other")
  && printed (`Assoc [ ("tool_input", `Assoc [ ("command", `String "lfm compile --json") ]) ])
  && not (printed (`Assoc [ ("tool_input", `Assoc [ ("command", `String "echo lfm compile") ]) ]))
