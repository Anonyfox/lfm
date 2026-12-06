open Lfm_base
module T = Lfm_tty.Tty

let version = "0.3.0-dev"

(* Until a command lands, it answers in its final report format with one finding, so its interface is
   already the one agents will use (rewrite/design.md, section 15, step 1). *)
let not_yet (p : Args.parsed) : Report.t =
  let what = "lfm " ^ p.command.name ^ Option.fold ~none:"" ~some:(( ^ ) " ") p.action in
  {
    command = p.command.name;
    headline = None;
    findings =
      [
        {
          rule = Rule_id.v "lfm.not-implemented";
          severity = Severity.Error;
          location = None;
          message = what ^ " is not implemented yet in the OCaml rewrite.";
          fix =
            "Use Go lfm 0.2.11 for this until it lands; the order of work is in rewrite/design.md, \
             section 15.";
        };
      ];
    next = "track the rewrite in rewrite/design.md";
  }

let print_report ~json ~strict (r : Report.t) =
  if json then print_endline (Json.to_string (Report.to_json r))
  else print_string (Render.report (T.detect Unix.stdout) r);
  Report.exit_code ~strict_warnings:strict r

let run (p : Args.parsed) =
  let json = Args.has p "json" in
  match p.command.name with
  | "version" ->
      let engines = Lfm_native.engines () in
      if json then
        print_endline
          (Json.to_string
             (`Assoc
                [
                  ("version", `String version);
                  ("engines", `Assoc (List.map (fun (k, v) -> (k, `String v)) engines));
                ]))
      else
        Printf.printf "lfm %s\nengines  %s\n" version
          (String.concat " · " (List.map (fun (k, v) -> k ^ " " ^ v) engines));
      0
  | _ -> print_report ~json ~strict:(Args.has p "strict-warnings") (not_yet p)

let main argv =
  match Args.parse argv with
  | Guide ->
      print_string (Render.guide (T.detect Unix.stdout));
      0
  | Help c ->
      print_string (Render.help (T.detect Unix.stdout) c);
      0
  | Run p -> run p
  | Usage_error { command; json; finding } ->
      let r : Report.t =
        {
          command = Option.fold ~none:"lfm" ~some:(fun (c : Spec.command) -> c.name) command;
          headline = None;
          findings = [ finding ];
          next = "fix the command line and run it again";
        }
      in
      if json then print_endline (Json.to_string (Report.to_json r))
      else prerr_string (Render.report (T.detect Unix.stderr) r);
      2
