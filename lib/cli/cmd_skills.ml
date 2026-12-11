open Lfm_base
module T = Lfm_tty.Tty
module S = Lfm_skills.Skills
open Output

let version = Version.current

let usage ~json message fix =
  print_report ~json ~strict:false
    (Report.make "skills"
       ~findings:[ Rule.report Cli_rules.usage message ~fix ]
       ~next:"run lfm skills for the list")

(* Install the skills under [base] ([shown] as the user wrote it): the body to print and the
   report. [hooks]: what hooking the harness lfm runs in said, for the notes; the command hooks it,
   never this, so nothing here reaches the user's home. *)
let install_into ~agents ~claude ~force ~hooks ~base ~shown =
  let claude_code =
    match Lfm_agent.Registry.find "claude" with Some h -> h.detect () | None -> false
  in
  let folders = S.choose ~version ~agents ~claude ~claude_code base in
  let results =
    List.map
      (fun (f : S.folder) ->
        let label = if shown = "." then f.rel else Filename.concat shown f.rel in
        (f, label, S.install ~version ~force (Filename.concat base f.rel)))
      folders
  in
  let failures =
    List.filter_map
      (fun (_, label, r) ->
        match r with
        | Error e ->
            Some
              (Rule.report Cli_rules.skills_install
                 (Printf.sprintf "Could not install into %s: %s." label e)
                 ~fix:"Run it where the folder is writable, or name another folder.")
        | Ok _ -> None)
      results
  in
  let both =
    List.for_all
      (fun rel ->
        match S.scan ~version (Filename.concat base rel) with Ok (_ :: _) -> true | _ -> false)
      [ S.agents_dir; S.claude_dir ]
  in
  let other, other_flag =
    if (List.hd folders).rel = S.claude_dir then (S.agents_dir, "--agents")
    else (S.claude_dir, "--claude")
  in
  let notes =
    (if both then
       [
         "lfm skills are in both .agents/skills and .claude/skills; OpenCode and Cursor read both \
          and list each skill twice. Keep both only when Claude Code and another agent share this \
          project.";
       ]
     else
       [
         Printf.sprintf "For %s, add %s (lfm skills install %s)." (S.readers other) other other_flag;
       ])
    @ hooks
  in
  let body caps =
    String.concat ""
      (List.map
         (fun ((f : S.folder), label, r) ->
           match r with
           | Error _ -> ""
           | Ok changes ->
               let head =
                 Printf.sprintf "  %s %s %s\n"
                   (T.styled caps T.Bold "\xe2\x9c\x93")
                   label
                   (T.styled caps T.Dim ("for " ^ f.readers ^ ", " ^ f.why))
               in
               if
                 changes <> []
                 && List.for_all (fun (c : S.change) -> c.action = S.Unchanged) changes
               then
                 head
                 ^ Printf.sprintf "    %s\n"
                     (T.styled caps T.Dim
                        (Printf.sprintf "all %d skills are current" (List.length changes)))
               else
                 head
                 ^ String.concat ""
                     (List.map
                        (fun (c : S.change) ->
                          Printf.sprintf "    %-9s %s%s\n" (S.action_name c.action) c.cname
                            (if c.reason = "" then "" else "  " ^ T.styled caps T.Dim c.reason))
                        changes))
         results)
    ^ "\n"
    ^ String.concat "" (List.map (fun n -> "  " ^ n ^ "\n") notes)
  in
  let installed =
    List.concat_map
      (fun (_, _, r) ->
        match r with
        | Ok changes ->
            List.map
              (fun (c : S.change) ->
                `Assoc
                  [
                    ("name", `String c.cname);
                    ("path", `String c.cpath);
                    ("action", `String (S.action_name c.action));
                    ("reason", `String c.reason);
                  ])
              changes
        | Error _ -> [])
      results
  in
  (* The headline says what happened: every folder, some, or none. *)
  let into =
    List.filter_map (fun (_, label, r) -> Result.to_option r |> Option.map (fun _ -> label)) results
  in
  let count = List.length (S.all ~version) in
  let headline =
    match into with
    | [] -> "installed no skills"
    | _ when failures = [] -> Printf.sprintf "installed %d skills" count
    | l -> Printf.sprintf "installed %d skills into %s only" count (Text.list_and l)
  in
  ( body,
    Report.make "skills" ~findings:failures ~headline
      ~data:
        [ ("installed", `List installed); ("notes", `List (List.map (fun n -> `String n) notes)) ]
      ~next:
        (if into = [] then
           "read each skill with lfm skills <topic>: the same text, for an agent that cannot \
            install it. A page starts with research"
         else
           "agents pick a skill by its description; one not loaded in this session reads the same \
            text with lfm skills <topic>. A page starts with research") )

(* lfm skills install [dir] [--agents] [--claude] [--global] [--force] (section 11). *)
let install ~json (p : Args.parsed) =
  let flag = Args.has p in
  match p.positionals with
  | [ d ] when flag Spec.global ->
      usage ~json
        (Printf.sprintf "--global installs into the home directory; leave out %s." (Text.quote d))
        "Drop the directory, or drop --global."
  | rest ->
      let base, shown =
        match rest with
        | d :: _ -> (d, d)
        | [] -> if flag Spec.global then (Lfm_agent.Harness.home (), "~") else (".", ".")
      in
      if not (Sys.file_exists base && Sys.is_directory base) then
        usage ~json (shown ^ " is no directory.") "Name an existing directory."
      else
        (* Inside a harness, its hooks come with the skills (section 8). *)
        let hooks =
          List.map (fun (h, s) -> Lfm_agent.Agent.here_message h s) (Lfm_agent.Agent.hook_here ())
        in
        let body, r =
          install_into ~agents:(flag Spec.agents) ~claude:(flag Spec.claude)
            ~force:(flag Spec.force) ~hooks ~base ~shown
        in
        print_report ~json ~strict:false ~body r

(* lfm skills [topic]: the list, or one skill's text. *)
let print ~json (p : Args.parsed) =
  match
    (List.find_opt (Args.has p) [ Spec.agents; Spec.claude; Spec.global; Spec.force ], p.positionals)
  with
  | Some f, _ ->
      usage ~json
        ("--" ^ f.long ^ " belongs to lfm skills install.")
        ("Run lfm skills install --" ^ f.long ^ ".")
  | None, [] ->
      let all = S.all ~version in
      let width = List.fold_left (fun m (s : S.skill) -> max m (String.length s.topic)) 0 all in
      let first (s : S.skill) =
        match Text.find s.description ". " with
        | Some i -> String.sub s.description 0 (i + 1)
        | None -> s.description
      in
      let notes =
        List.map snd (S.outdated_notes ~show:Render.relative (S.find ~version (Sys.getcwd ())))
      in
      let body caps =
        String.concat ""
          (List.map
             (fun (s : S.skill) ->
               Printf.sprintf "  %s  %s\n"
                 (T.styled caps T.Bold (Printf.sprintf "%-*s" width s.topic))
                 (first s))
             all)
        ^ String.concat "" (List.map (fun n -> "\n  " ^ T.styled caps T.Dim n ^ "\n") notes)
      in
      print_report ~json ~strict:false ~body
        (Report.make "skills" ~headline:"skills for agents, in the order a page needs them"
           ~data:
             [
               ( "skills",
                 `List
                   (List.map
                      (fun (s : S.skill) ->
                        `Assoc
                          [
                            ("topic", `String s.topic);
                            ("name", `String s.name);
                            ("description", `String s.description);
                          ])
                      all) );
               ("notes", `List (List.map (fun n -> `String n) notes));
             ]
           ~next:
             "lfm skills <topic> prints one; lfm skills install puts all of them where your agent \
              loads them")
  | None, topic :: _ -> (
      match S.get ~version topic with
      | Some s ->
          if json then
            print_report ~json ~strict:false
              (Report.make "skills"
                 ~data:
                   [
                     ("topic", `String s.topic); ("name", `String s.name); ("text", `String s.text);
                   ]
                 ~next:"follow it")
          else (
            quietly (fun () -> print_string s.text);
            0)
      | None ->
          usage ~json
            (Printf.sprintf "No skill named %s.%s" (Text.quote topic)
               (match Fuzzy.closest topic (S.topics ()) with
               | Some t -> Printf.sprintf " Did you mean %s?" t
               | None -> ""))
            ("Run lfm skills for the list: " ^ String.concat ", " (S.topics ()) ^ "."))

let run ~json (action : Spec.skills) p =
  match action with Install -> install ~json p | Print -> print ~json p

let%test
    "install says what happened: into a folder it cannot write, no skills, and how to read them" =
  Lfm_testkit.with_temp_dir "skills-ro" (fun dir ->
      Unix.chmod dir 0o500;
      let _, r =
        install_into ~agents:true ~claude:false ~force:false ~hooks:[] ~base:dir ~shown:dir
      in
      Unix.chmod dir 0o700;
      r.headline = Some "installed no skills"
      && r.findings <> []
      && Text.contains r.next "lfm skills <topic>")
