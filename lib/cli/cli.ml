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
        | Site { pages; scope = [ path ]; _ } ->
            List.find_opt (fun (pg : Lfm_site.Discover.page) -> pg.path = path) pages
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

(* lfm compile [target…]: every page under the targets, rendered in memory; published only when clean. *)
let compile_cmd ~json (p : Args.parsed) =
  (* Per-page work spreads over every core (section 10); the result is the same either way. *)
  Lfm_par.run @@ fun par ->
  let t0 = Unix.gettimeofday () in
  let strict = Args.has p "strict-warnings" in
  let targets = match p.positionals with [] -> [ "." ] | l -> l in
  (* Two targets in one site would compile it twice; each site (or standalone page) runs once. *)
  let projects =
    List.fold_left
      (fun acc target ->
        let r =
          Lfm_compile.Prof.stage "discover" (fun () ->
              Lfm_site.Discover.discover Lfm_compile.Project.fs target)
        in
        let key = match r with Ok (Site { root; _ }) -> Some root | _ -> None in
        match (key, r) with
        | Some k, Ok (Site s) -> (
            match List.assoc_opt (Some k) acc with
            | Some (Ok (Lfm_site.Discover.Site prev)) ->
                ( Some k,
                  Ok
                    (Lfm_site.Discover.Site
                       { prev with scope = List.sort_uniq compare (prev.scope @ s.scope) }) )
                :: List.remove_assoc (Some k) acc
            | _ -> acc @ [ (key, r) ])
        | _ -> acc @ [ (None, r) ])
      [] targets
  in
  let reports =
    List.map
      (fun (_, discovered) ->
        match discovered with
        | Error ds -> (0, ds, None, (0, 0.))
        | Ok project -> (
            let root =
              match project with
              | Lfm_site.Discover.Site { root; _ } -> root
              | Standalone pg -> pg.dir
            in
            let run () =
              let r = Lfm_compile.Build.compile ~par project in
              let dir = Lfm_compile.Build.output_dir project in
              let errors =
                List.exists (fun (d : Diagnostic.t) -> d.severity = Severity.Error) r.findings
              in
              if errors then (r.pages, r.findings, None, r.encoded)
              else
                match
                  Lfm_compile.Prof.stage "publish" @@ fun () ->
                  Lfm_compile.Publish.publish ~par ~keep_rest:r.partial ~dir r.outputs
                with
                | Ok () ->
                    (* After a full build, the cache keeps only what this site uses (6.3). *)
                    (if not r.partial then
                       match r.cache with
                       | Some (cache, used) -> Lfm_compile.Media.sweep ~cache ~used
                       | None -> ());
                    (r.pages, r.findings, Some dir, r.encoded)
                | Error e ->
                    ( r.pages,
                      r.findings
                      @ [
                          {
                            rule = Rule_id.v "build.failed";
                            severity = Severity.Error;
                            location = None;
                            message = "Could not write the output: " ^ e;
                            fix = "Check that the folder is writable.";
                          };
                        ],
                      None,
                      r.encoded )
            in
            match
              Lfm_compile.Lock.with_lock ~root
                ~on_wait:(fun () -> prerr_endline "waiting for another compile of this site…")
                run
            with
            | Ok r -> r
            | Error e ->
                ( 0,
                  [
                    {
                      rule = Rule_id.v "build.failed";
                      severity = Severity.Error;
                      location = None;
                      message = e;
                      fix =
                        "Wait for it to finish, or stop it; a lock left by a finished process is \
                         taken over.";
                    };
                  ],
                  None,
                  (0, 0.) )))
      projects
  in
  let pages = List.fold_left (fun a (n, _, _, _) -> a + n) 0 reports in
  let findings = List.concat_map (fun (_, f, _, _) -> f) reports in
  let dirs = List.filter_map (fun (_, _, d, _) -> d) reports in
  let encoded, seconds =
    List.fold_left (fun (n, s) (_, _, _, (n', s')) -> (n + n', s +. s')) (0, 0.) reports
  in
  let ms = (Unix.gettimeofday () -. t0) *. 1000. in
  let r : Report.t = { command = "compile"; headline = None; findings; next = "" } in
  let e = Report.errors r and w = Report.warnings r in
  let headline =
    Printf.sprintf "compiled %d page%s in %.0f ms · %d error%s · %d warning%s" pages
      (if pages = 1 then "" else "s")
      ms e
      (if e = 1 then "" else "s")
      w
      (if w = 1 then "" else "s")
    (* Encode work appears only when it happened (6.4). *)
    ^
    if encoded = 0 then ""
    else
      Printf.sprintf " · encoded %d image file%s, %.1f s" encoded
        (if encoded = 1 then "" else "s")
        seconds
  in
  let next =
    if e > 0 then "fix the first error above and compile again"
    else if w > 0 then "resolve the warnings; a page is done at 0 errors and 0 warnings"
    else "deploy " ^ String.concat ", " (List.map Render.relative dirs)
  in
  print_report ~json ~strict { r with headline = Some headline; next }

(* lfm init [path] [--site]: a page that compiles cleanly, or a site with its home page. *)
let init_cmd ~json (p : Args.parsed) =
  let dir = match p.positionals with [ d ] -> d | _ -> "." in
  let site = Args.has p "site" in
  match Lfm_compile.Init.plan ~site dir with
  | Error ds ->
      print_report ~json ~strict:false
        {
          command = "init";
          headline = None;
          findings = ds;
          next = "choose an empty folder and run lfm init again";
        }
  | Ok plan -> (
      match Lfm_compile.Init.apply plan with
      | Error e ->
          print_report ~json ~strict:false
            {
              command = "init";
              headline = None;
              findings =
                [
                  {
                    rule = Rule_id.v "lfm.init";
                    severity = Severity.Error;
                    location = None;
                    message = "Could not write: " ^ e;
                    fix = "Check that the folder is writable.";
                  };
                ];
              next = "fix the folder and run lfm init again";
            }
      | Ok () ->
          let what =
            match plan.kind with
            | `Site -> "a site with its home page"
            | `Site_page -> "a page in this site"
            | `Standalone -> "a standalone page"
          in
          print_report ~json ~strict:false
            {
              command = "init";
              headline =
                Some
                  (Printf.sprintf "created %s in %s (%d files)" what (Render.relative dir)
                     (List.length plan.files));
              findings = [];
              next =
                (match plan.kind with
                | `Site_page -> "run lfm compile, then start with research: lfm skills research"
                | _ ->
                    "set url and language in the config, run lfm compile, then start with \
                     research: lfm skills research");
            })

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
  | "init" -> init_cmd ~json p
  | "compile" -> compile_cmd ~json p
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
