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
  let next =
    if e > 0 then "fix the first error above and compile again"
    else if w > 0 then "resolve the warnings; a page is done at 0 errors and 0 warnings"
    else if s.published = [] then
      "nothing was published: create a page with lfm init <folder>, then compile again"
    else "deploy " ^ String.concat ", " (List.map Render.relative s.published)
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
  let body _ = String.concat "" (List.map (fun l -> "  " ^ l ^ "\n") unhooked) in
  let r =
    if unhooked = [] then r
    else { r with data = r.data @ [ ("hooks", `List (List.map (fun l -> `String l) unhooked)) ] }
  in
  print_report ~body ~json ~strict:(Args.has p Spec.strict)
    { r with headline = Some headline; next }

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
                 | `Site_page -> "run lfm compile, then start with research: lfm skills research"
                 | _ ->
                     "set url and language in the config, run lfm compile, then start with \
                      research: lfm skills research")))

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
      let print l = quietly (fun () -> print_endline l) in
      match
        Lfm_par.run (fun par ->
            Lfm_dev.Dev.run ~par ~port ~open_:(List.mem_assoc "open" p.flags) ~print project)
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
           ~next:"edit pages as usual: each edit answers with what changed")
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
            ^ Printf.sprintf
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
              ~next:"fix what it reports, or set its level in lfm.json" )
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
