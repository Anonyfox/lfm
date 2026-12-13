open Lfm_base
open Output

(* lfm init [path] [--site]: a page that compiles cleanly, or a site with its home page. *)
let run ~json (p : Args.parsed) =
  let dir = match p.positionals with [ d ] -> d | _ -> "." in
  let site = Args.has p Spec.site in
  match Lfm_compile.Init.plan ~site dir with
  | Error ds ->
      print_report ~json ~strict:false
        (failed "init" ds "choose an empty folder and run lfm init again")
  | Ok plan -> (
      match Lfm_compile.Init.apply plan with
      | Error e ->
          print_report ~json ~strict:false
            (failed "init"
               [
                 Rule.report Lfm_compile.Compile_rules.init ("Could not write: " ^ e)
                   ~fix:"Check that the folder is writable.";
               ]
               "fix the folder and run lfm init again")
      | Ok () ->
          let what =
            match plan.kind with
            | `Site -> "a site with its home page"
            | `Site_page -> "a page in this site"
            | `Standalone -> "a standalone page"
          in
          (* Inside a harness, its hooks come with the page (section 8), told in one line each:
             what they do in this session, or what to do instead. *)
          let here = Lfm_agent.Agent.hook_here () in
          (* A site's pages share the skills its root got. *)
          let skills = if plan.kind = `Site_page then [] else Cmd_skills.for_new_page dir in
          let lines =
            List.map fst skills @ List.map (fun (h, s) -> Lfm_agent.Agent.here_message h s) here
          in
          let installed = skills <> [] && List.for_all snd skills in
          print_report ~json ~strict:false ~body:(Output.lines lines)
            (Report.make "init"
               ~data:[ ("hooks", `List (List.map (fun l -> `String l) lines)) ]
               ~headline:
                 (Printf.sprintf "created %s in %s (%d files)" what (Render.relative dir)
                    (List.length plan.files))
               ~next:
                 (match plan.kind with
                 | `Site_page -> "follow lfm's next step for the page, which starts with research"
                 | _ when installed ->
                     "set url and language in the config, then follow lfm's next step, which \
                      starts with research"
                 | _ ->
                     "set url and language in the config, run lfm skills install, then follow \
                      lfm's next step, which starts with research")))
