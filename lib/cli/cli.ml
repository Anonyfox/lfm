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

let failed command findings next : Report.t = { command; headline = None; findings; next }

(* lfm config <page> [key]: the effective config, each value with the file and line it comes from. *)
let config_cmd ~json (p : Args.parsed) =
  let dir, key =
    match p.positionals with [ d ] -> (d, None) | [ d; k ] -> (d, Some k) | _ -> (".", None)
  in
  let dir =
    if String.length dir > 1 && dir.[String.length dir - 1] = '/' then
      String.sub dir 0 (String.length dir - 1)
    else dir
  in
  match Lfm_site.Discover.discover Lfm_compile.Project.fs dir with
  | Error ds ->
      print_report ~json ~strict:false
        (failed "config" ds "fix the folders above, then run lfm config again")
  | Ok project -> (
      let page =
        match project with
        | Standalone pg -> Some pg
        | Site { pages = [ pg ]; _ } -> Some pg
        | Site _ -> None
      in
      match page with
      | None ->
          print_report ~json ~strict:false
            (failed "config"
               [
                 {
                   rule = Rule_id.v "lfm.usage";
                   severity = Severity.Error;
                   location = None;
                   message = dir ^ " is not one page.";
                   fix = "Name a page folder: lfm config <page>.";
                 };
               ]
               "run lfm config with a page folder")
      | Some pg -> (
          match Lfm_compile.Project.config project pg with
          | Error ds ->
              print_report ~json ~strict:false
                (failed "config" ds "fix the config above, then run lfm config again")
          | Ok cfg ->
              let leaves = Lfm_site.Config.flatten cfg in
              let leaves =
                match key with
                | None -> leaves
                | Some k ->
                    List.filter
                      (fun (path, _) ->
                        path = k
                        || String.length path > String.length k
                           && String.sub path 0 (String.length k + 1) = k ^ ".")
                      leaves
              in
              if key <> None && leaves = [] then
                print_report ~json ~strict:false
                  (failed "config"
                     [
                       {
                         rule = Rule_id.v "config.unknown-key";
                         severity = Severity.Error;
                         location = None;
                         message = Printf.sprintf "%s has no key %s." pg.path (Option.get key);
                         fix = "Run lfm config " ^ dir ^ " to see every key.";
                       };
                     ]
                     "run lfm config without a key")
              else begin
                (* Origins relative to the site's root (or the page), as an agent would type them. *)
                let base =
                  match project with Site { root; _ } -> root | Standalone pg -> pg.dir
                in
                let rel f =
                  let pre = base ^ "/" in
                  let lp = String.length pre in
                  if String.length f > lp && String.sub f 0 lp = pre then
                    String.sub f lp (String.length f - lp)
                  else f
                in
                let where (o : Lfm_site.Config.origin) =
                  Printf.sprintf "%s:%d" (rel o.file) o.span.start.line
                in
                if json then
                  print_endline
                    (Json.to_string
                       (`Assoc
                          [
                            ("page", `String pg.path);
                            ("config", Lfm_site.Config.to_json cfg);
                            ( "origins",
                              `Assoc
                                (List.map
                                   (fun (k, (v : Lfm_site.Config.t)) ->
                                     (k, `String (where v.origin)))
                                   leaves) );
                          ]))
                else begin
                  let caps = T.detect Unix.stdout in
                  let w = List.fold_left (fun m (k, _) -> max m (String.length k)) 0 leaves in
                  Printf.printf "%s\n\n" (T.styled caps T.Bold ("config of " ^ pg.path));
                  List.iter
                    (fun (k, (v : Lfm_site.Config.t)) ->
                      Printf.printf "  %-*s  %s  %s\n" w k
                        (Json.to_string (Lfm_site.Config.to_json v))
                        (T.styled caps T.Dim (where v.origin)))
                    leaves
                end;
                0
              end))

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
  | "config" -> config_cmd ~json p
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
