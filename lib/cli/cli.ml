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
    Lfm_compile.Compile.targets ~par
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
  print_report ~json ~strict:(Args.has p Spec.strict) { r with headline = Some headline; next }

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
          print_report ~json ~strict:false
            (Report.make "init"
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

(* The commands the rewrite has; every other command in Spec answers that it is not here yet. *)
let handlers =
  [
    ("version", version_cmd);
    ("config", config_cmd);
    ("init", init_cmd);
    ("compile", compile_cmd);
    ("check", check_cmd);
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
