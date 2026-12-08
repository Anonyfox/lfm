open Lfm_base
module T = Lfm_tty.Tty

let version = "0.3.0-dev"

(* Until a command lands, it answers in its final report format with one finding, so its interface is
   already the one agents will use (rewrite/design.md, section 15, step 1). *)
let not_yet (p : Args.parsed) =
  let what = "lfm " ^ p.command.name ^ Option.fold ~none:"" ~some:(( ^ ) " ") p.action in
  Report.make p.command.name
    ~findings:
      [
        Rule.report Cli_rules.not_implemented
          (what ^ " is not implemented yet in the OCaml rewrite.")
          ~fix:
            "Use Go lfm 0.2.11 for this until it lands; the order of work is in rewrite/design.md, \
             section 15.";
      ]
    ~next:"track the rewrite in rewrite/design.md"

(* A reader that goes away (lfm compile | head) is not an error: the output it no longer wants is
   dropped. SIGPIPE is ignored, so a write fails with EPIPE instead of killing the process. *)
let broken_pipe = function
  | Sys_error m -> String.ends_with ~suffix:"Broken pipe" m
  | Unix.Unix_error (Unix.EPIPE, _, _) -> true
  | _ -> false

(* Every command answers with one report: JSON on stdout, or text for people on [stream]. *)
let emit ?body ?(stream = `Stdout) ~json (r : Report.t) =
  if json then print_endline (Json.to_string (Report.to_json r))
  else
    match stream with
    | `Stdout -> print_string (Render.report ?body (T.detect Unix.stdout) r)
    | `Stderr -> prerr_string (Render.report ?body (T.detect Unix.stderr) r)

(* Output a reader may have stopped reading (lfm compile | head): the exit code stands. *)
let quietly f = try f () with e when broken_pipe e -> ()

(* A command-line mistake exits 2, whichever command found it; otherwise the report decides. *)
let exit_code ~strict (r : Report.t) =
  if List.exists (fun (d : Diagnostic.t) -> d.rule = Rule.id Cli_rules.usage) r.findings then 2
  else Report.exit_code ~strict_warnings:strict r

let print_report ?body ~json ~strict (r : Report.t) =
  quietly (fun () -> emit ?body ~json r);
  exit_code ~strict r

let failed command findings next = Report.make command ~findings ~next

(* lfm config <page> [key]: the effective config, each value with the file and line it comes from. *)
let config_cmd ~json (p : Args.parsed) =
  (* The spec requires the page, so the parser never hands over none; a key may follow. *)
  let dir, key =
    match p.positionals with
    | d :: k :: _ -> (d, Some k)
    | [ d ] -> (d, None)
    | [] -> invalid_arg "config: the parser lets no call without its page through"
  in
  let fail findings next = print_report ~json ~strict:false (failed "config" findings next) in
  (* A key is dotted parts, none of them empty: "", ".url" and "a." name nothing. *)
  let malformed =
    Option.fold ~none:false ~some:(fun k -> k = "" || List.mem "" (String.split_on_char '.' k)) key
  in
  if malformed then
    print_report ~json ~strict:false
      (Report.make "config"
         ~findings:
           [
             Rule.report Cli_rules.usage
               (Printf.sprintf "%s is not a key." (Text.quote (Option.value ~default:"" key)))
               ~fix:"Name a key by its dotted path, such as offers.main.price.";
           ]
         ~next:"run lfm config <page> to see every key")
  else
    match Lfm_site.Discover.discover Lfm_compile.Project.fs dir with
    | Error ds -> fail ds "fix the folders above, then run lfm config again"
    | Ok project -> (
        let page =
          match project with
          | Standalone pg -> Some pg
          (* A page's own folder: a group holding one page is not that page. *)
          | Site { pages; scope = [ path ]; _ } ->
              List.find_opt
                (fun (pg : Lfm_site.Discover.page) -> pg.path = path && pg.dir = Fs.absolute dir)
                pages
          | Site _ -> None
        in
        match page with
        | None ->
            fail
              [
                Rule.report Cli_rules.usage (dir ^ " is not one page.")
                  ~fix:"Name a page folder: lfm config <page>.";
              ]
              "run lfm config with a page folder"
        | Some pg -> (
            match Lfm_compile.Project.config project pg with
            | Error ds -> fail ds "fix the config above, then run lfm config again"
            | Ok cfg -> (
                (* One resolution for both outputs: the key's value, and its leaves under the key. *)
                let shown =
                  match key with
                  | None -> Ok cfg
                  | Some k -> (
                      match Lfm_site.Config.find cfg k with None -> Error k | Some v -> Ok v)
                in
                let leaves =
                  Result.map
                    (fun v ->
                      match key with
                      | None -> Lfm_site.Config.flatten v
                      | Some k ->
                          List.map
                            (fun (path, x) -> ((if path = "" then k else k ^ "." ^ path), x))
                            (Lfm_site.Config.flatten v))
                    shown
                in
                match leaves with
                | Error k ->
                    fail
                      [
                        Rule.report Cli_rules.unknown_key
                          (Printf.sprintf "%s has no key %s." pg.path k)
                          ~fix:("Run lfm config " ^ dir ^ " to see every key.");
                      ]
                      "run lfm config without a key"
                | Ok leaves ->
                    (* Origins relative to the site's root (or the page), as an agent would type them. *)
                    let base =
                      match project with Site { root; _ } -> root | Standalone pg -> pg.dir
                    in
                    let where (o : Lfm_site.Config.origin) =
                      Printf.sprintf "%s:%d" (Fs.relative ~base o.file) o.span.start.line
                    in
                    let body caps =
                      let w = List.fold_left (fun m (k, _) -> max m (String.length k)) 0 leaves in
                      String.concat ""
                        (List.map
                           (fun (k, (v : Lfm_site.Config.t)) ->
                             Printf.sprintf "  %-*s  %s  %s\n" w (Render.printable k)
                               (Render.printable (Json.to_string (Lfm_site.Config.to_json v)))
                               (T.styled caps T.Dim (Render.printable (where v.origin))))
                           leaves)
                    in
                    (* With a key: its documentation, and only its part of the config, in both forms. *)
                    let doc =
                      Option.bind key (fun k ->
                          let top =
                            match String.index_opt k '.' with
                            | Some i -> String.sub k 0 i
                            | None -> k
                          in
                          List.find_opt
                            (fun (d : Lfm_site.Schema.key) -> d.name = top)
                            Lfm_site.Schema.keys)
                    in
                    let shown = Result.to_option shown in
                    let body caps =
                      Option.fold ~none:""
                        ~some:(fun (d : Lfm_site.Schema.key) -> "  " ^ d.doc ^ "\n\n")
                        doc
                      ^ body caps
                    in
                    print_report ~body ~json ~strict:false
                      (Report.make "config" ~headline:("config of " ^ pg.path)
                         ~data:
                           ([
                              ("page", `String pg.path);
                              ("config", Option.fold ~none:`Null ~some:Lfm_site.Config.to_json shown);
                              ( "origins",
                                `Assoc
                                  (List.map
                                     (fun (k, (v : Lfm_site.Config.t)) ->
                                       (k, `String (where v.origin)))
                                     leaves) );
                            ]
                           @ Option.fold ~none:[]
                               ~some:(fun (d : Lfm_site.Schema.key) -> [ ("doc", `String d.doc) ])
                               doc)
                         ~next:"change a value in the file named beside it, then run lfm compile")))
        )

let plural n word = Printf.sprintf "%d %s%s" n word (if n = 1 then "" else "s")

(* lfm compile [target…]: every page under the targets, rendered in memory; published only when clean. *)
let compile_cmd ~json (p : Args.parsed) =
  (* Per-page work spreads over every core (section 10); the result is the same either way. *)
  Lfm_par.run @@ fun par ->
  let t0 = Unix.gettimeofday () in
  let targets = match p.positionals with [] -> [ "." ] | l -> l in
  (* People see the wait as it happens; JSON says so in the one report. *)
  let waited = ref false in
  let s =
    Lfm_compile.Compile.targets ~par ~around:Lfm_agent.Service.around
      ~on_wait:(fun () ->
        waited := true;
        if not json then
          quietly (fun () -> prerr_endline "waiting for another compile of this site…"))
      targets
  in
  let r =
    Report.make "compile" ~findings:s.findings
      ~data:(if !waited then [ ("waited", `Bool true) ] else [])
      ~next:""
  in
  let e = Report.errors r and w = Report.warnings r in
  let headline =
    Printf.sprintf "compiled %s in %.0f ms · %s · %s" (plural s.pages "page")
      ((Unix.gettimeofday () -. t0) *. 1000.)
      (plural e "error") (plural w "warning")
    (* Encode work appears only when it happened (6.4). *)
    ^
    if s.encoded = 0 then ""
    else Printf.sprintf " · encoded %s, %.1f s" (plural s.encoded "image file") s.encode_seconds
  in
  let step = Lfm_compile.Compile.next s in
  let next = step.text in
  let r =
    {
      r with
      data =
        (r.data
        @ [ ("step", Lfm_compile.Compile.next_json step) ]
        @
        if s.briefs = [] then []
        else [ ("briefs", `List (List.map Lfm_compile.Brief.to_json s.briefs)) ]);
    }
  in
  (* Skill copies an older lfm wrote: told once per folder and version, always in --json. *)
  let copies = Lfm_skills.Skills.find ~version (Sys.getcwd ()) in
  let outdated =
    List.filter_map
      (fun (c : Lfm_skills.Skills.copy) ->
        if c.state = Lfm_skills.Skills.Outdated then
          Some (Filename.dirname (Filename.dirname c.path))
        else None)
      copies
    |> List.sort_uniq compare
  in
  let skill_notes =
    List.map
      (fun folder ->
        ( folder,
          Printf.sprintf "lfm skills in %s are outdated; lfm skills install %s updates them"
            (Render.relative folder)
            (Render.relative (Filename.dirname (Filename.dirname folder))) ))
      outdated
  in
  let first_time folder =
    let cache =
      match Sys.getenv_opt "XDG_CACHE_HOME" with
      | Some d when d <> "" && not (Filename.is_relative d) -> d
      | _ -> Filename.concat (Lfm_agent.Harness.home ()) ".cache"
    in
    let real = try Unix.realpath folder with Unix.Unix_error _ -> folder in
    let stamp =
      Filename.concat
        (Filename.concat cache "lfm/skill-notices")
        (Digest.to_hex (Digest.string (real ^ "\000" ^ version)))
    in
    if Sys.file_exists stamp then false
    else (
      (try Fs.write_atomic stamp "" with Sys_error _ | Unix.Unix_error _ -> ());
      true)
  in
  let shown_notes =
    if json then []
    else List.filter_map (fun (f, n) -> if first_time f then Some n else None) skill_notes
  in
  let r =
    if copies = [] then r
    else
      {
        r with
        data =
          r.data
          @ [
              ( "skills",
                `List
                  (List.map
                     (fun (c : Lfm_skills.Skills.copy) ->
                       `Assoc
                         [
                           ("name", `String c.name);
                           ("path", `String c.path);
                           ("version", `String c.version);
                           ("state", `String (Lfm_skills.Skills.state_name c.state));
                         ])
                     copies) );
              ("skillNotes", `List (List.map (fun (_, n) -> `String n) skill_notes));
            ];
      }
  in
  (* Inside a harness without lfm's hooks, the agent learns it here, where it is already looking. *)
  let unhooked =
    List.map
      (fun (h : Lfm_agent.Harness.t) ->
        Printf.sprintf
          "%s has no lfm hooks: run lfm agent attach (outside any sandbox) so each edit answers by \
           itself"
          h.name)
      (Lfm_agent.Agent.unhooked ())
  in
  (* The release gate also holds a page short of built: a clean report on research alone is not done. *)
  let strict = Args.has p Spec.strict in
  let held =
    match Lfm_compile.Compile.unfinished s with
    | Some b when strict ->
        let module B = Lfm_compile.Brief in
        [
          Printf.sprintf "not done: %s is still in the %s phase"
            (if b.path = "/" && List.length s.briefs <= 1 then "the page" else b.path)
            (B.phase_name b.phase);
        ]
    | _ -> []
  in
  let body _ =
    String.concat "" (List.map (fun l -> "  " ^ l ^ "\n") (held @ unhooked @ shown_notes))
  in
  let r =
    if unhooked = [] then r
    else { r with data = r.data @ [ ("hooks", `List (List.map (fun l -> `String l) unhooked)) ] }
  in
  let r = match held with [ h ] -> { r with data = r.data @ [ ("held", `String h) ] } | _ -> r in
  let code = print_report ~body ~json ~strict { r with headline = Some headline; next } in
  if code = 0 && held <> [] then 1 else code

(* lfm check <target>: any built page or site, paired with its source when it has one. *)
let check_cmd ~json (p : Args.parsed) =
  Lfm_par.run @@ fun par ->
  let t0 = Unix.gettimeofday () in
  let target = match p.positionals with [ t ] -> t | _ -> "." in
  let value (f : Spec.flag) = Option.join (List.assoc_opt f.long p.flags) in
  let s =
    Lfm_compile.Inspect.run ~par ?origin:(value Spec.origin) ?source:(value Spec.source)
      ?lang:(Option.join (List.assoc_opt "lang" p.flags))
      target
  in
  let r =
    Report.make "check" ~findings:s.findings
      ~data:
        ([ ("target", `String s.target); ("pages", `Int s.pages) ]
        @ (match s.source with Some src -> [ ("source", `String src) ] | None -> [])
        @
        if s.skipped = [] then []
        else [ ("skipped", `Assoc (List.map (fun (rule, why) -> (rule, `String why)) s.skipped)) ])
      ~next:""
  in
  let e = Report.errors r and w = Report.warnings r in
  let headline =
    Printf.sprintf "checked %s of %s in %.0f ms%s · %s · %s"
      (if Lfm_compile.Inspect.text_target s.target then "the text" else plural s.pages "page")
      (Render.relative s.target)
      ((Unix.gettimeofday () -. t0) *. 1000.)
      (match s.source with Some src -> " against its source " ^ Render.relative src | None -> "")
      (plural e "error") (plural w "warning")
  in
  let body =
    if s.skipped = [] then None
    else
      Some
        (fun _ ->
          (* One line per reason, its rules first. *)
          let reasons = List.sort_uniq compare (List.map snd s.skipped) in
          String.concat ""
            (List.map
               (fun why ->
                 Printf.sprintf "  skipped %s: %s\n"
                   (String.concat ", "
                      (List.sort_uniq compare
                         (List.filter_map
                            (fun (r, w) -> if w = why then Some r else None)
                            s.skipped)))
                   why)
               reasons))
  in
  let next =
    if e > 0 then "fix the first error above and check again"
    else if w > 0 then "resolve the warnings; a page is done at 0 errors and 0 warnings"
    else if s.pages = 0 then "point lfm check at a built page, an output folder or a URL"
    else "nothing left to fix"
  in
  print_report ?body ~json ~strict:(Args.has p Spec.strict)
    { r with headline = Some headline; next }

(* lfm init [path] [--site]: a page that compiles cleanly, or a site with its home page. *)
let init_cmd ~json (p : Args.parsed) =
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
          let lines = List.map (fun (h, s) -> Lfm_agent.Agent.here_message h s) here in
          let body _ = String.concat "" (List.map (fun l -> "  " ^ l ^ "\n") lines) in
          print_report ~json ~strict:false ~body
            (Report.make "init"
               ~data:[ ("hooks", `List (List.map (fun l -> `String l) lines)) ]
               ~headline:
                 (Printf.sprintf "created %s in %s (%d files)" what (Render.relative dir)
                    (List.length plan.files))
               ~next:
                 (match plan.kind with
                 | `Site_page -> "follow lfm's next step for the page, which starts with research"
                 | _ ->
                     "set url and language in the config, run lfm skills install, then follow \
                      lfm's next step, which starts with research")))

let version_cmd ~json (_ : Args.parsed) =
  let engines = Lfm_native.engines () in
  let body _ =
    Printf.sprintf "engines  %s\n"
      (String.concat " · " (List.map (fun (k, v) -> k ^ " " ^ v) engines))
  in
  print_report ~body ~json ~strict:false
    (Report.make "version" ~headline:("lfm " ^ version)
       ~data:
         [
           ("version", `String version);
           ("engines", `Assoc (List.map (fun (k, v) -> (k, `String v)) engines));
         ]
       ~next:"run lfm for the guide")

(* lfm fmt [target…]: every template and config file under the targets in canonical form. *)
let fmt_cmd ~json (p : Args.parsed) =
  let targets = match p.positionals with [] -> [ "." ] | l -> l in
  let changed = ref [] and unchanged = ref 0 and findings = ref [] in
  List.iter
    (fun t ->
      match Lfm_site.Discover.discover Lfm_compile.Project.fs t with
      | Error ds -> findings := !findings @ ds
      | Ok project ->
          let r = Lfm_compile.Fmt.run project in
          changed := !changed @ r.changed;
          unchanged := !unchanged + r.unchanged;
          findings := !findings @ r.findings)
    targets;
  let changed = List.sort_uniq compare !changed in
  let body caps =
    String.concat ""
      (List.map
         (fun f ->
           "  " ^ T.styled caps T.Dim "formatted" ^ "  "
           ^ Render.printable (Render.relative f)
           ^ "\n")
         changed)
  in
  print_report ~json ~strict:false
    ?body:(if changed = [] then None else Some body)
    (Report.make "fmt" ~findings:!findings
       ~headline:
         (Printf.sprintf "formatted %s · %d already in form"
            (plural (List.length changed) "file")
            !unchanged)
       ~data:
         [
           ("formatted", `List (List.map (fun f -> `String f) changed));
           ("unchanged", `Int !unchanged);
         ]
       ~next:
         (if !findings <> [] then "fix the files above, then run lfm fmt again"
          else "run lfm compile"))

(* lfm dev [path]: serve the site, recompiling on every change (section 9). *)
let dev_cmd ~json (p : Args.parsed) =
  let dir = match p.positionals with d :: _ -> d | [] -> "." in
  let value long = Option.join (List.assoc_opt long p.flags) in
  let port =
    match value "port" with
    | None -> Ok 8080
    | Some s -> (
        match int_of_string_opt s with Some n when n >= 0 && n < 65536 -> Ok n | _ -> Error s)
  in
  match (port, Lfm_site.Discover.discover Lfm_compile.Project.fs dir) with
  | Error s, _ ->
      print_report ~json ~strict:false
        (Report.make "dev"
           ~findings:
             [
               Rule.report Cli_rules.usage
                 (Printf.sprintf "%s is not a port." (Text.quote s))
                 ~fix:"Give a number from 0 to 65535; 0 picks a free one.";
             ]
           ~next:"run lfm dev with a port number")
  | _, Error ds ->
      print_report ~json ~strict:false
        (failed "dev" ds "fix the folders above, then run lfm dev again")
  | Ok port, Ok project -> (
      let log =
        Lfm_tty.Log.create
          ~out:(fun s ->
            quietly (fun () ->
                print_string s;
                flush stdout))
          (T.detect Unix.stdout)
      in
      match
        Lfm_par.run (fun par ->
            Lfm_dev.Dev.run ~par ~port ~open_:(List.mem_assoc "open" p.flags) ~log project)
      with
      | Lfm_dev.Dev.Already url ->
          print_report ~json ~strict:false
            (Report.make "dev"
               ~headline:("lfm dev is already serving this site at " ^ url)
               ~data:[ ("url", `String url) ]
               ~next:("open " ^ url))
      | Lfm_dev.Dev.Served -> 0
      | Lfm_dev.Dev.Failed why ->
          print_report ~json ~strict:false
            (Report.make "dev"
               ~findings:
                 [
                   Rule.report Lfm_compile.Compile_rules.failed why
                     ~fix:"Free the port, or pass --port 0.";
                 ]
               ~next:"run lfm dev again"))

(* lfm agent attach|detach|status|hook|wait (section 8). *)
let agent_cmd ~json (p : Args.parsed) =
  let module A = Lfm_agent in
  let value (f : Spec.flag) = Option.join (List.assoc_opt f.long p.flags) in
  let results rs =
    `List
      (List.map
         (fun ((h : A.Harness.t), (r : A.Harness.result)) ->
           `Assoc
             [
               ("harness", `String h.id);
               ("path", `String r.path);
               ("changed", `Bool r.changed);
               ("message", `String r.message);
             ])
         rs)
  in
  let body rs caps =
    String.concat ""
      (List.map
         (fun ((h : A.Harness.t), (r : A.Harness.result)) ->
           Printf.sprintf "  %-13s %s  %s\n" h.name
             (T.styled caps T.Dim (Render.printable r.path))
             r.message)
         rs)
  in
  match p.action with
  | Some "hook" -> (
      (* Called by a harness: its payload on stdin, its answer on stdout, never a failure. *)
      match Option.bind (value Spec.harness) A.Registry.find with
      | None -> 0
      | Some harness ->
          (* A harness pipes its payload; a terminal has none to give, and reading it would wait. *)
          let input =
            if Unix.isatty Unix.stdin then ""
            else try In_channel.input_all stdin with Sys_error _ -> ""
          in
          let out =
            Lfm_par.run (fun par -> A.Hook.run ~par ~harness ~stop:(Args.has p Spec.stop) ~input ())
          in
          if out <> "" then quietly (fun () -> print_string out);
          0)
  | Some "attach" ->
      let rs = A.Agent.attach () in
      print_report ~json ~strict:false ~body:(body rs)
        (Report.make "agent"
           ~headline:
             (if rs = [] then "no harness found on this machine"
              else Printf.sprintf "attached to %s" (plural (List.length rs) "harness"))
           ~data:[ ("attached", results rs) ]
           ~next:
             (if rs = [] then
                "run lfm compile after each edit; lfm agent attach hooks an agent installed later"
              else "edit pages as usual: each edit answers with what changed"))
  | Some "detach" ->
      let rs = A.Agent.detach () in
      print_report ~json ~strict:false ~body:(body rs)
        (Report.make "agent" ~headline:"lfm's hooks removed"
           ~data:[ ("detached", results rs) ]
           ~next:"run lfm agent attach to install them again")
  | Some "status" ->
      let all = A.Agent.status () in
      let broken = List.filter (fun (s : A.Agent.status) -> not s.works) all in
      let body caps =
        String.concat ""
          (List.map
             (fun (s : A.Agent.status) ->
               Printf.sprintf "  %-13s %s · %s · %s\n" s.harness.name
                 (if s.on_machine then "on this machine" else T.styled caps T.Dim "not installed")
                 (if s.hooked then T.styled caps T.Green "hooked" else "not hooked")
                 (if s.works then "self-test passed" else T.styled caps T.Red "self-test FAILED"))
             all)
      in
      print_report ~json ~strict:false ~body
        (Report.make "agent"
           ~findings:
             (List.map
                (fun (s : A.Agent.status) ->
                  Rule.report Cli_rules.agent_selftest
                    (Printf.sprintf "The %s adapter fails its self-test." s.harness.name)
                    ~fix:"Report this to lfm; the harness may have changed its hook format.")
                broken)
           ~headline:
             (Printf.sprintf "%d of %d harnesses hooked"
                (List.length (List.filter (fun (s : A.Agent.status) -> s.hooked) all))
                (List.length all))
           ~data:
             [
               ( "harnesses",
                 `List
                   (List.map
                      (fun (s : A.Agent.status) ->
                        `Assoc
                          [
                            ("id", `String s.harness.id);
                            ("onMachine", `Bool s.on_machine);
                            ("hooked", `Bool s.hooked);
                            ("selftest", `Bool s.works);
                          ])
                      all) );
             ]
           ~next:"run lfm agent attach to hook the harnesses on this machine")
  | Some "wait" -> (
      let dir = match p.positionals with d :: _ -> d | [] -> Sys.getcwd () in
      match A.Hook.project_of (Fs.absolute dir) with
      | None ->
          print_report ~json ~strict:false
            (Report.make "agent"
               ~findings:
                 [
                   Rule.report Cli_rules.usage
                     (dir ^ " is in no lfm site or page.")
                     ~fix:"Run it inside a site or page.";
                 ]
               ~next:"run lfm agent wait inside a site")
      | Some project -> (
          match A.Agent.wait (A.State.root project) with
          | Some event ->
              print_report ~json ~strict:false
                (Report.make "agent" ~headline:"a new verdict"
                   ~data:[ ("event", event) ]
                   ~next:"run lfm compile for the findings")
          | None -> 1))
  | _ -> print_report ~json ~strict:false (not_yet p)

(* Words of [s] in lines of at most [width] characters (a word longer stands alone). *)
let wrap width s =
  let words = List.filter (( <> ) "") (String.split_on_char ' ' s) in
  let lines, last =
    List.fold_left
      (fun (lines, cur) w ->
        if cur = "" then (lines, w)
        else if Utf8.length cur + 1 + Utf8.length w > width then (cur :: lines, w)
        else (lines, cur ^ " " ^ w))
      ([], "") words
  in
  List.rev (if last = "" then lines else last :: lines)

let family r =
  let id = Rule_id.to_string (Rule.id r) in
  match String.index_opt id '.' with Some i -> String.sub id 0 i | None -> id

let level_name r = if Rule.severity r = Severity.Error then "error" else "warn"

let rule_json r =
  `Assoc
    [
      ("id", `String (Rule_id.to_string (Rule.id r)));
      ("family", `String (family r));
      ("level", `String (level_name r));
      ("summary", `String (Rule.summary r));
      ("help", Option.fold ~none:`Null ~some:(fun h -> `String h) (Rule.help r));
      ("fixed", `Bool (Rule.fixed r));
    ]

(* lfm rules [id|family]: the catalogue by family, one family, or one rule explained; the report and
   the text body that goes with it. *)
let rules_report target =
  let all =
    List.sort
      (fun a b -> compare (Rule_id.to_string (Rule.id a)) (Rule_id.to_string (Rule.id b)))
      (Rule.catalogue ())
  in
  let id r = Rule_id.to_string (Rule.id r) in
  let families = List.sort_uniq compare (List.map family all) in
  let listing rules caps =
    let w = 2 + List.fold_left (fun m r -> max m (String.length (id r))) 0 rules in
    String.concat "\n"
      (List.map
         (fun f ->
           let mine = List.filter (fun r -> family r = f) rules in
           T.styled caps T.Bold f ^ "\n"
           ^ String.concat ""
               (List.mapi
                  (fun _ r ->
                    (* A warning says so after its summary, within the width. *)
                    let warning = Rule.severity r = Severity.Warning in
                    let lines = wrap (96 - 4 - w - if warning then 7 else 0) (Rule.summary r) in
                    let tag = if warning then T.styled caps T.Dim " (warn)" else "" in
                    String.concat ""
                      (List.mapi
                         (fun k l ->
                           if k = 0 then
                             Printf.sprintf "    %-*s%s%s\n" w (id r) l
                               (if List.length lines = 1 then tag else "")
                           else
                             Printf.sprintf "    %*s%s%s\n" w "" l
                               (if k = List.length lines - 1 then tag else ""))
                         lines))
                  mine))
         (List.sort_uniq compare (List.map family rules)))
  in
  match target with
  | None | Some "" ->
      ( Some (listing all),
        Report.make "rules"
          ~headline:
            (Printf.sprintf "%d rules in %d families" (List.length all) (List.length families))
          ~data:[ ("rules", `List (List.map rule_json all)) ]
          ~next:"run lfm rules <id> to explain one, or lfm rules <family> for one family" )
  | Some target -> (
      match List.find_opt (fun r -> id r = target) all with
      | Some r ->
          let body caps =
            Rule.summary r ^ "\n\n"
            ^ Option.fold ~none:""
                ~some:(fun h -> String.concat "\n" (wrap 96 h) ^ "\n\n")
                (Rule.help r)
            ^
            if Rule.fixed r then
              Printf.sprintf
                "Level: %s, fixed. It holds every page to lfm's process, so config cannot change \
                 it; resolve what it reports.\n"
                (level_name r)
            else
              Printf.sprintf
                "Default: %s. Set its level (off, warn or error) under rules in lfm.json:\n\n\
                \  %s\n\n\
                 %s\n"
                (level_name r)
                (T.styled caps T.Bold (Printf.sprintf "\"rules\": {\"%s\": \"off\"}" target))
                (T.styled caps T.Dim
                   "In a site, lfm-root.json sets the levels; a page may only raise them.")
          in
          ( Some body,
            Report.make "rules" ~headline:target
              ~data:[ ("rule", rule_json r) ]
              ~next:
                (if Rule.fixed r then "fix what it reports"
                 else "fix what it reports, or set its level in lfm.json") )
      | None when List.mem target families ->
          let mine = List.filter (fun r -> family r = target) all in
          ( Some (listing mine),
            Report.make "rules"
              ~headline:(Printf.sprintf "%d %s rules" (List.length mine) target)
              ~data:[ ("rules", `List (List.map rule_json mine)) ]
              ~next:"run lfm rules <id> to explain one" )
      | None ->
          let near = Fuzzy.closest target (List.map id all @ families) in
          ( None,
            Report.make "rules"
              ~findings:
                [
                  Rule.report Cli_rules.usage
                    (Printf.sprintf "%s is no rule or family of lfm." (Text.quote target))
                    ~fix:
                      (match near with
                      | Some n -> Printf.sprintf "Did you mean %s? Run lfm rules for the list." n
                      | None -> "Run lfm rules for the list.");
                ]
              ~next:"run lfm rules for the catalogue" ))

let rules_cmd ~json (p : Args.parsed) =
  let body, r = rules_report (match p.positionals with t :: _ -> Some t | [] -> None) in
  print_report ?body ~json ~strict:false r

let%test "lfm rules: the catalogue, a family, a rule explained, a near miss as a usage error" =
  let data r k = List.assoc_opt k r.Report.data in
  let count r = match data r "rules" with Some (`List l) -> List.length l | _ -> -1 in
  let _, all = rules_report None
  and _, links = rules_report (Some "links")
  and _, one = rules_report (Some "copy.tells")
  and _, miss = rules_report (Some "copy.tell") in
  count all = List.length (Rule.catalogue ())
  && count links > 0
  && count links < count all
  && (match data one "rule" with
    | Some (`Assoc f) -> List.assoc_opt "level" f = Some (`String "warn")
    | _ -> false)
  && exit_code ~strict:false miss = 2
  && List.exists (fun (d : Diagnostic.t) -> Text.contains d.fix "copy.tells") miss.findings

let%test "lfm rules never offers to switch off a fixed rule" =
  let body, r = rules_report (Some "concept.evidence") in
  let text = match body with Some b -> b T.plain | None -> "" in
  Text.contains text "fixed"
  && (not (Text.contains text "\"off\""))
  && (not (Text.contains r.next "lfm.json"))
  &&
  match List.assoc_opt "rule" r.data with
  | Some (`Assoc f) -> List.assoc_opt "fixed" f = Some (`Bool true)
  | _ -> false

(* lfm skills [topic] | install [dir] [--agents] [--claude] [--global] [--force] (section 11). *)
let skills_cmd ~json (p : Args.parsed) =
  let module S = Lfm_skills.Skills in
  let flag f = List.mem_assoc f p.flags in
  let usage message fix =
    print_report ~json ~strict:false
      (Report.make "skills" ~findings:[ Rule.report Cli_rules.usage message ~fix ] ~next:"run lfm skills for the list")
  in
  let outdated root =
    (* One note per folder holding copies an older lfm wrote. *)
    List.filter_map (fun (c : S.copy) -> if c.state = S.Outdated then Some (Filename.dirname (Filename.dirname c.path)) else None)
      (S.find ~version root)
    |> List.sort_uniq compare
    |> List.map (fun folder ->
           Printf.sprintf "lfm skills in %s are outdated; lfm skills install %s updates them" (Render.relative folder)
             (Render.relative (Filename.dirname (Filename.dirname folder))))
  in
  match p.positionals with
  | "install" :: rest -> (
      match rest with
      | _ :: _ :: _ -> usage "lfm skills install takes one directory." "Name one directory, or none for here."
      | [ d ] when flag "global" -> usage (Printf.sprintf "--global installs into the home directory; leave out %s." (Text.quote d)) "Drop the directory, or drop --global."
      | _ -> (
          let base, shown =
            match rest with
            | [ d ] -> (d, d)
            | _ -> if flag "global" then (Lfm_agent.Harness.home (), "~") else (".", ".")
          in
          if not (Sys.file_exists base && Sys.is_directory base) then usage (shown ^ " is no directory.") "Name an existing directory."
          else
            let claude_code = match Lfm_agent.Registry.find "claude" with Some h -> h.detect () | None -> false in
            let folders = S.choose ~version ~agents:(flag "agents") ~claude:(flag "claude") ~claude_code base in
            let results =
              List.map
                (fun (f : S.folder) ->
                  let label = if shown = "." then f.rel else Filename.concat shown f.rel in
                  (f, label, S.install ~version ~force:(flag "force") (Filename.concat base f.rel)))
                folders
            in
            let failures =
              List.filter_map
                (fun (_, label, r) ->
                  match r with
                  | Error e -> Some (Rule.report Cli_rules.skills_install (Printf.sprintf "Could not install into %s: %s." label e) ~fix:"Run it where the folder is writable, or name another folder.")
                  | Ok _ -> None)
                results
            in
            (* Inside a harness, its hooks come with the skills (section 8). *)
            let hooks = List.map (fun (h, s) -> Lfm_agent.Agent.here_message h s) (Lfm_agent.Agent.hook_here ()) in
            let both =
              List.for_all (fun rel -> match S.scan ~version (Filename.concat base rel) with Ok (_ :: _) -> true | _ -> false) [ S.agents_dir; S.claude_dir ]
            in
            let other, other_flag = if (List.hd folders).rel = S.claude_dir then (S.agents_dir, "--agents") else (S.claude_dir, "--claude") in
            let notes =
              (if both then [ "lfm skills are in both .agents/skills and .claude/skills; OpenCode and Cursor read both and list each skill twice. Keep both only when Claude Code and another agent share this project." ]
               else [ Printf.sprintf "For %s, add %s (lfm skills install %s)." (S.readers other) other other_flag ])
              @ hooks
            in
            let body caps =
              String.concat ""
                (List.map
                   (fun ((f : S.folder), label, r) ->
                     match r with
                     | Error _ -> ""
                     | Ok changes ->
                         let head = Printf.sprintf "  %s %s %s\n" (T.styled caps T.Bold "\xe2\x9c\x93") label (T.styled caps T.Dim ("for " ^ f.readers ^ ", " ^ f.why)) in
                         if changes <> [] && List.for_all (fun (c : S.change) -> c.action = "unchanged") changes then
                           head ^ Printf.sprintf "    %s\n" (T.styled caps T.Dim (Printf.sprintf "all %d skills are current" (List.length changes)))
                         else
                           head
                           ^ String.concat ""
                               (List.map
                                  (fun (c : S.change) ->
                                    Printf.sprintf "    %-9s %s%s\n" c.action c.cname (if c.reason = "" then "" else "  " ^ T.styled caps T.Dim c.reason))
                                  changes))
                   results)
              ^ "\n" ^ String.concat "" (List.map (fun n -> "  " ^ n ^ "\n") notes)
            in
            let installed =
              List.concat_map
                (fun (_, _, r) ->
                  match r with
                  | Ok changes -> List.map (fun (c : S.change) -> `Assoc [ ("name", `String c.cname); ("path", `String c.cpath); ("action", `String c.action); ("reason", `String c.reason) ]) changes
                  | Error _ -> [])
                results
            in
            print_report ~json ~strict:false ~body
              (Report.make "skills" ~findings:failures
                 ~headline:(Printf.sprintf "installed %d skills" (List.length (S.all ~version)))
                 ~data:[ ("installed", `List installed); ("notes", `List (List.map (fun n -> `String n) notes)) ]
                 ~next:"agents pick a skill by its description; one not loaded in this session reads the same text with lfm skills <topic>. A page starts with research")))
  | _ when List.exists flag [ "agents"; "claude"; "global"; "force" ] ->
      let f = List.find flag [ "agents"; "claude"; "global"; "force" ] in
      usage ("--" ^ f ^ " belongs to lfm skills install.") ("Run lfm skills install --" ^ f ^ ".")
  | [] ->
      let all = S.all ~version in
      let width = List.fold_left (fun m (s : S.skill) -> max m (String.length s.topic)) 0 all in
      let first (s : S.skill) = match Text.find s.description ". " with Some i -> String.sub s.description 0 (i + 1) | None -> s.description in
      let notes = outdated (Sys.getcwd ()) in
      let body caps =
        String.concat ""
          (List.map (fun (s : S.skill) -> Printf.sprintf "  %s  %s\n" (T.styled caps T.Bold (Printf.sprintf "%-*s" width s.topic)) (first s)) all)
        ^ String.concat "" (List.map (fun n -> "\n  " ^ T.styled caps T.Dim n ^ "\n") notes)
      in
      print_report ~json ~strict:false ~body
        (Report.make "skills" ~headline:"skills for agents, in the order a page needs them"
           ~data:
             [ ("skills", `List (List.map (fun (s : S.skill) -> `Assoc [ ("topic", `String s.topic); ("name", `String s.name); ("description", `String s.description) ]) all));
               ("notes", `List (List.map (fun n -> `String n) notes)) ]
           ~next:"lfm skills <topic> prints one; lfm skills install puts all of them where your agent loads them")
  | [ topic ] -> (
      match S.get ~version topic with
      | Some s ->
          if json then print_report ~json ~strict:false (Report.make "skills" ~data:[ ("topic", `String s.topic); ("name", `String s.name); ("text", `String s.text) ] ~next:"follow it")
          else (quietly (fun () -> print_string s.text); 0)
      | None ->
          usage
            (Printf.sprintf "No skill named %s.%s" (Text.quote topic)
               (match Fuzzy.closest topic (S.topics ()) with Some t -> Printf.sprintf " Did you mean %s?" t | None -> ""))
            ("Run lfm skills for the list: " ^ String.concat ", " (S.topics ()) ^ "."))
  | _ -> usage "lfm skills takes one topic, or install and a directory." "Name one topic, or use lfm skills install [directory]."
[@@ocamlformat "disable"]

(* The commands the rewrite has; every other command in Spec answers that it is not here yet. *)
let handlers =
  [
    ("version", version_cmd);
    ("config", config_cmd);
    ("init", init_cmd);
    ("compile", compile_cmd);
    ("check", check_cmd);
    ("rules", rules_cmd);
    ("fmt", fmt_cmd);
    ("agent", agent_cmd);
    ("dev", dev_cmd);
    ("skills", skills_cmd);
  ]

let run (p : Args.parsed) =
  let json = Args.has p Spec.json in
  match List.assoc_opt p.command.name handlers with
  | Some handler -> handler ~json p
  | None -> print_report ~json ~strict:(Args.has p Spec.strict) (not_yet p)

let%test "every handler belongs to a command the command line knows" =
  List.for_all
    (fun (name, _) -> List.exists (fun (c : Spec.command) -> c.name = name) Spec.commands)
    handlers

let dispatch argv =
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
  | Help { command = c; json = true } ->
      quietly (fun () ->
          emit ~json:true
            (Report.make c.name
               ~data:
                 [ ("usage", `String (Spec.usage c)); ("help", `String (Render.help T.plain c)) ]
               ~next:("run " ^ Spec.usage c)));
      0
  | Help { command = c; json = false } ->
      quietly (fun () -> print_string (Render.help (T.detect Unix.stdout) c));
      0
  | Run p -> run p
  | Usage_error { command; json; finding } ->
      quietly (fun () ->
          emit ~stream:`Stderr ~json
            (Report.make
               (Option.fold ~none:"lfm" ~some:(fun (c : Spec.command) -> c.name) command)
               ~findings:[ finding ] ~next:"fix the command line and run it again"));
      2

(* Anything unexpected is a finding with exit code 3, in the command's own format, never an OCaml
   "Fatal error" that would read as a command-line mistake. *)
let internal ~command e backtrace =
  Report.make command
    ~findings:
      [
        Rule.report Cli_rules.internal
          ("lfm failed: " ^ Printexc.to_string e
          ^ if backtrace = "" then "" else "\n" ^ String.trim backtrace)
          ~fix:"This is a bug in lfm. Report it with the command you ran and this message.";
      ]
    ~next:"report the bug; meanwhile, Go lfm 0.2.11 handles this command"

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

let%test "a command-line mistake exits 2, whichever command reports it" =
  let usage = Rule.report Cli_rules.usage "m" ~fix:"f" in
  exit_code ~strict:false (Report.make "config" ~findings:[ usage ] ~next:"n") = 2
  && exit_code ~strict:false (Report.make "config" ~next:"n") = 0
  && match Args.parse [ "bogus" ] with Args.Usage_error _ -> true | _ -> false

(* ── The guidance agents read (section 11) ── *)

let%test "the root SKILL.md names every skill, and only commands and topics lfm has" =
  let module S = Lfm_skills.Skills in
  let text = S.root in
  let words_after prefix =
    let rec go i acc =
      match Text.find ~from:i text prefix with
      | None -> acc
      | Some a ->
          let s = a + String.length prefix in
          let e = ref s in
          while !e < String.length text && ((text.[!e] >= 'a' && text.[!e] <= 'z') || text.[!e] = '-') do incr e done;
          go !e (String.sub text s (!e - s) :: acc)
    in
    go 0 []
  in
  let commands = List.map (fun (c : Spec.command) -> c.name) Spec.commands in
  (match S.frontmatter text with
  | Ok (name, d) -> name = "lfm" && Utf8.length d >= 200 && Utf8.length d <= 1024 && Text.contains d "Use when" && Text.contains d "Not for"
  | Error _ -> false)
  && List.for_all (fun t -> Text.contains text ("lfm-" ^ t)) (S.topics ())
  && List.for_all (fun w -> w = "" || List.mem w commands) (words_after "`lfm ")
  && List.for_all (fun w -> w = "" || w = "install" || List.mem w (S.topics ())) (words_after "`lfm skills ")
[@@ocamlformat "disable"]

(* Any concrete look in guidance becomes what a generator makes: a font, a colour, a style word or an
   example value is copied, not considered. Guidance names criteria, quantities and slots. *)
let%fixture common_families =
  [
    "lora";
    "literata";
    "georgia";
    "garamond";
    "eb garamond";
    "source serif";
    "source sans";
    "ibm plex";
    "ibm plex sans";
    "merriweather";
    "playfair";
    "playfair display";
    "helvetica";
    "verdana";
    "times new roman";
    "noto sans";
    "noto serif";
    "nunito";
    "raleway";
    "work sans";
    "oswald";
    "libre baskerville";
    "crimson";
  ]

let%fixture registers =
  [
    "modern";
    "premium";
    "clean";
    "minimal";
    "minimalist";
    "elegant";
    "sleek";
    "luxury";
    "luxurious";
    "bold";
    "playful";
    "warm";
    "cozy";
    "friendly";
    "professional";
    "sophisticated";
    "vibrant";
    "fresh";
    "edgy";
    "classic";
    "timeless";
    "editorial";
    "technical";
    "corporate";
    "trendy";
    "stylish";
    "chic";
    "rustic";
    "whimsical";
    "quirky";
    "calm";
    "airy";
    "quiet";
  ]

(* The uses of those words that name no style, each with why. *)
let%fixture allowed =
  [
    ("warm", "never cream, beige, ivory or other warm off-whites", "a prohibited colour range");
    ("warm", "warm off-whites and", "a prohibited colour range");
    ("professional", "a professional answering", "a research role of who wrote a voice");
  ]

let%fixture word_char c =
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_'

(* [w] in [s] with neither a word character nor [extra] beside it. *)
let%fixture whole ?(extra = "") s w =
  let n = String.length s and m = String.length w in
  let edge i = i < 0 || i >= n || not (word_char s.[i] || String.contains extra s.[i]) in
  let rec go i =
    match Text.find ~from:i s w with
    | Some k -> (edge (k - 1) && edge (k + m)) || go (k + 1)
    | None -> false
  in
  m > 0 && go 0

let%fixture colour_value line =
  let n = String.length line in
  let hex i =
    let rec count j =
      if j < n && String.contains "0123456789abcdefABCDEF" line.[j] then count (j + 1) else j
    in
    let e = count (i + 1) in
    let len = e - i - 1 in
    len >= 3 && len <= 8
    && (i = 0 || not (word_char line.[i - 1] || line.[i - 1] = '&'))
    && (e >= n || not (word_char line.[e] || line.[e] = '-'))
  in
  let rec hashes i =
    match String.index_from_opt line i '#' with Some k -> hex k || hashes (k + 1) | None -> false
  in
  hashes 0
  || List.exists
       (fun f ->
         whole line (f ^ "(")
         || Text.contains line (" " ^ f ^ "(")
         || String.starts_with ~prefix:(f ^ "(") line)
       [ "rgb"; "rgba"; "hsl"; "hsla"; "oklch"; "oklab"; "lab"; "lch" ]

let%fixture example_value line =
  List.exists
    (fun lead ->
      let rec go i =
        match Text.find ~from:i line lead with
        | None -> false
        | Some k ->
            let j = ref (k + String.length lead) in
            while !j < String.length line && String.contains " :," line.[!j] do
              incr j
            done;
            !j > k + String.length lead
            && !j < String.length line
            && (line.[!j] = '"'
               || Text.at line !j "\xe2\x80\x9c"
               || (line.[!j] >= 'A' && line.[!j] <= 'Z'))
            || go (k + 1)
      in
      go 0)
    [ "e.g."; "for example"; "such as" ]

let%fixture plants ?(styles = true) text used =
  List.concat
    (List.mapi
       (fun n line ->
         let low = String.lowercase_ascii line in
         let at kind what = Printf.sprintf "%s %S in line %d: %s" kind what (n + 1) (String.trim line) in
         List.filter_map
           (fun f ->
             if (not (String.starts_with ~prefix:"-" f)) && f <> "sans-serif" && f <> "monospace" && whole ~extra:"-" low f then Some (at "font" f) else None)
           (Lfm_check.Stock.families @ common_families)
         @ (if colour_value line then [ at "colour" line ] else [])
         @ (if example_value line then [ at "example value" line ] else [])
         @
         if not styles then []
         else
           List.filter_map
             (fun w ->
               if not (whole low w) then None
               else
                 match List.find_opt (fun (aw, phrase, _) -> aw = w && Text.contains low phrase) allowed with
                 | Some ((_, phrase, _) as a) -> Hashtbl.replace used phrase (); ignore a; None
                 | None -> Some (at "style word" w))
             registers)
       (String.split_on_char '\n' text))
[@@ocamlformat "disable"]

let%test "guidance plants no defaults: skills, the root SKILL.md and the AGENTS.md lfm init writes"
    =
  let used = Hashtbl.create 8 in
  let texts =
    ("SKILL.md", Lfm_skills.Skills.root)
    :: ("AGENTS.md", Lfm_compile.Init.agents)
    :: List.map
         (fun (s : Lfm_skills.Skills.skill) -> ("skill " ^ s.topic, s.text))
         (Lfm_skills.Skills.all ~version:"dev")
  in
  let found =
    List.concat_map (fun (name, t) -> List.map (fun p -> name ^ ": " ^ p) (plants t used)) texts
  in
  List.iter prerr_endline found;
  let unused = List.filter (fun (_, phrase, _) -> not (Hashtbl.mem used phrase)) allowed in
  List.iter
    (fun (w, p, _) -> prerr_endline (Printf.sprintf "allowed phrase never used: %s %S" w p))
    unused;
  found = [] && unused = []

(* Example values in rule help that name what the rule detects, so an author recognises a finding. *)
let%fixture allowed_hints = [ "such as \"trusted by\""; "such as \"Learn more\"" ]

let%test "no rule's summary or help suggests a font, a colour or an example value" =
  let used = Hashtbl.create 1 in
  let found =
    List.concat_map
      (fun r ->
        List.map
          (fun p -> Rule_id.to_string (Rule.id r) ^ ": " ^ p)
          (plants ~styles:false
             (List.fold_left
                (fun t h -> Text.replace_all t ~sub:h ~by:"")
                (Rule.summary r ^ "\n" ^ Option.value ~default:"" (Rule.help r))
                allowed_hints)
             used))
      (Rule.catalogue ())
  in
  List.iter prerr_endline found;
  found = []
