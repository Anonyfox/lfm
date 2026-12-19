(* The program: argv in, one command's report out, the exit code. Each command lives in its own
   module; this one only dispatches. *)
open Lfm_base
module T = Lfm_tty.Tty
open Output

(* Every command and action has its handler: the match over the verb is exhaustive. *)
let run (p : Args.parsed) =
  let json = Args.has p Spec.json in
  match p.verb with
  | Init -> Cmd_init.run ~json p
  | Compile -> Cmd_compile.run ~json p
  | Check -> Cmd_check.run ~json p
  | Dev -> Cmd_dev.run ~json p
  | Fmt -> Cmd_fmt.run ~json p
  | Migrate -> Cmd_migrate.run ~json p
  | Config -> Cmd_config.run ~json p
  | Rules -> Cmd_rules.run ~json p
  | Skills action -> Cmd_skills.run ~json action p
  | Agent action -> Cmd_agent.run ~json action p
  | Tools tool -> Cmd_tools.run ~json tool p
  | Book Next -> Cmd_book.run ~json p
  | Paper Cite -> Cmd_paper.run ~json p
  | Version -> Cmd_version.run ~json p

let dispatch = function
  | [ "dev"; "--inherited-lock"; root ] -> Cmd_dev.detached root
  | argv -> (
      match Args.parse argv with
      (* Help as JSON is a report like any other, its text as data. *)
      | Guide { json = true } ->
          quietly (fun () ->
              emit ~json:true
                (Report.make "lfm"
                   ~data:[ ("guide", `String (Render.guide T.plain)) ]
                   ~next:"run a command"));
          0
      | Guide { json = false } ->
          quietly (fun () -> print_string (Render.guide (T.detect Unix.stdout)));
          0
      | Help { command = c; action; json = true } ->
          let usage = match action with Some a -> Spec.action_usage c a | None -> Spec.usage c in
          let name = match action with Some a -> c.name ^ " " ^ a.word | None -> c.name in
          quietly (fun () ->
              emit ~json:true
                (Report.make name
                   ~data:
                     [ ("usage", `String usage); ("help", `String (Render.help ?action T.plain c)) ]
                   ~next:("run " ^ usage)));
          0
      | Help { command = c; action; json = false } ->
          quietly (fun () -> print_string (Render.help ?action (T.detect Unix.stdout) c));
          0
      | Run p -> run p
      | Usage_error { command; json; finding } ->
          quietly (fun () ->
              emit ~stream:`Stderr ~json
                (Report.make
                   (Option.fold ~none:"lfm" ~some:(fun (c : Spec.command) -> c.name) command)
                   ~findings:[ finding ] ~next:"fix the command line and run it again"));
          2)

(* Anything unexpected is a finding with exit code 3, in the command's own format, never an OCaml
   "Fatal error" that would read as a command-line mistake. *)
let internal ~command e backtrace =
  Report.make command
    ~findings:
      [
        Rule.report Cli_rules.internal
          ("lfm failed: " ^ Printexc.to_string e
          ^ if backtrace = "" then "" else "\n" ^ String.trim backtrace)
          ~fix:
            "This is a bug in lfm. Report it at https://github.com/Anonyfox/lfm/issues with the \
             command you ran, lfm version and this message.";
      ]
    ~next:"report the bug at https://github.com/Anonyfox/lfm/issues"

let run argv =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  (* A bug's report carries where it happened. *)
  Printexc.record_backtrace true;
  (* Every write goes through [quietly], so a reader that went away never ends a command early: an
     exception here, a broken pipe included, is a bug. *)
  match dispatch argv with
  | code -> code
  | exception e ->
      let command =
        match List.find_opt (fun a -> not (String.starts_with ~prefix:"-" a)) argv with
        | Some c when Spec.find c <> None -> c
        | _ -> "lfm"
      in
      let r = internal ~command e (Printexc.get_backtrace ()) in
      (try emit ~stream:`Stderr ~json:(Args.wants_json argv) r with _ -> ());
      3

(* The exit code once the output is flushed: a reader that went away changes nothing; output that
   could not be written (a full disk) means lfm failed, exit 3, even when the command succeeded. *)
let main argv =
  let code = run argv in
  let flushed oc = match flush oc with () -> true | exception e -> broken_pipe e in
  let out_ok = flushed stdout in
  let err_ok = flushed stderr in
  if out_ok && err_ok then code
  else (
    (try prerr_endline "lfm: the output could not be written." with Sys_error _ -> ());
    3)

let%test "a vanished reader is quiet; anything else unexpected is an lfm.internal finding" =
  broken_pipe (Sys_error "Broken pipe")
  && (not (broken_pipe Not_found))
  &&
  match (internal ~command:"compile" Not_found "").findings with
  | [ d ] -> Rule_id.to_string d.rule = "lfm.internal" && d.message = "lfm failed: Not_found"
  | _ -> false
