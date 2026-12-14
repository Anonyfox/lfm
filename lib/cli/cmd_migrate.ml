open Lfm_base
module T = Lfm_tty.Tty
module Plan = Lfm_migrate.Plan
module Run = Lfm_migrate.Run
open Output

let plural = Human.plural
let strs l = `List (List.map (fun s -> `String s) l)
let dir_name d = if d = "" then "./" else d ^ "/"

(* Entries grouped by what they have in common: [key] gives each its group and its part. *)
let grouped key l =
  List.fold_left
    (fun acc x ->
      let g, part = key x in
      match List.assoc_opt g acc with
      | Some parts -> (g, parts @ [ part ]) :: List.remove_assoc g acc
      | None -> (g, [ part ]) :: acc)
    [] l
  |> List.rev

let some_of l =
  match l with
  | [ x ] -> x
  | x :: rest when List.length rest > 2 -> Printf.sprintf "%s and %d more" x (List.length rest)
  | l -> String.concat ", " l

let summary (p : Plan.t) (proof : Run.proof) caps =
  let dim = T.styled caps T.Dim in
  let width = List.fold_left (fun w (pg : Plan.page) -> max w (String.length pg.path)) 0 p.pages in
  let pages =
    List.map
      (fun (pg : Plan.page) ->
        Printf.sprintf "%-*s  %s" width pg.path
          (if pg.old_dir = pg.new_dir then dim "in place"
           else dim (dir_name pg.old_dir ^ " →") ^ " " ^ dir_name pg.new_dir))
      p.pages
  in
  let components =
    List.map
      (fun (c, users) -> Printf.sprintf "%s %s" c (dim ("← " ^ plural (List.length users) "page")))
      p.components
  in
  (* Kept entries by folder, and folders that keep the same entries as one line. *)
  let kept =
    grouped (fun k -> (Filename.dirname k, Filename.basename k)) p.kept
    |> grouped (fun (dir, names) ->
        (String.concat "  " names, dir_name (if dir = "." then "" else dir)))
    |> List.map (fun (names, dirs) -> some_of dirs ^ "  " ^ dim names)
  in
  (* Dropped levels by rule: "links.literal (/afterwork/)". *)
  let dropped =
    grouped
      (fun d ->
        match String.index_opt d ' ' with
        | Some k -> (String.sub d 0 k, String.sub d (k + 1) (String.length d - k - 1))
        | None -> (d, ""))
      p.dropped
    |> List.map (fun (rule, pages) -> rule ^ "  " ^ dim (plural (List.length pages) "page"))
  in
  let section title l = if l = [] then [] else dim title :: List.map (fun s -> "  " ^ s) l in
  lines
    (section "pages" pages
    @ section "shared components" components
    @ section "kept as they are (not lfm's; the agent decides)" kept
    @ section "rule levels dropped (rules lfm no longer has)" dropped
    @
    if proof.unverified = [] then []
    else section "not compared (no current output/ to compare with)" [ some_of proof.unverified ])
    caps

let run ~json (p : Args.parsed) =
  let path = match p.positionals with [] -> "." | d :: _ -> d in
  let write = Args.has p Spec.write in
  match Plan.make path with
  | Error `Migrated ->
      print_report ~json ~strict:false
        (Report.make "migrate" ~headline:"nothing to migrate: this is an lfm project already"
           ~next:"run lfm compile")
  | Error `Empty ->
      print_report ~json ~strict:false
        (failed "migrate"
           [
             Rule.report Cli_rules.usage
               "This folder holds no Go lfm project (a folder with lfm.json and index.html.tmpl)."
               ~fix:"Run lfm migrate in the Go project's folder, or in the folder holding several.";
           ]
           "point lfm migrate at the Go project")
  | Ok plan ->
      let proof = Run.prove plan in
      let findings = plan.findings @ proof.findings in
      let errors =
        List.length (List.filter (fun (d : Diagnostic.t) -> d.severity = Severity.Error) findings)
      in
      let applied, findings =
        if write && errors = 0 then
          match Run.apply plan with
          | Ok () -> (true, findings)
          | Error e ->
              ( false,
                findings
                @ [
                    Rule.report Lfm_migrate.Migrate_rules.write e
                      ~fix:
                        "Commit or stash first; after a failed write, git restore . && git clean \
                         -fd brings the project back.";
                  ] )
        else (false, findings)
      in
      let what =
        Printf.sprintf "%s%s · %s · %d files moved · %s"
          (plural (List.length plan.pages) "page")
          (if plan.site then " in a site at " ^ dir_name plan.site_dir else "")
          (plural (List.length plan.components) "shared component")
          (List.length plan.moves)
          (if proof.ran then Printf.sprintf "%d compared with their old output" proof.compared
           else "not built until the layout errors are fixed")
      in
      let headline = (if applied then "migrated " else "plan: ") ^ what in
      let next =
        if applied then
          "run lfm compile, finish what lfm skills migrate lists for the agent, then commit"
        else if errors > 0 then
          "fix the findings in the Go projects (git keeps every step), then run lfm migrate again"
        else if write then "commit or stash, then run lfm migrate --write again"
        else "run lfm migrate --write to apply this plan"
      in
      print_report ~json ~strict:false ~body:(summary plan proof)
        (Report.make "migrate" ~headline ~findings
           ~data:
             [
               ("written", `Bool applied);
               ( "pages",
                 `List
                   (List.map
                      (fun (pg : Plan.page) ->
                        `Assoc
                          [
                            ("path", `String pg.path);
                            ("from", `String pg.old_dir);
                            ("to", `String pg.new_dir);
                          ])
                      plan.pages) );
               ("site", if plan.site then `String plan.site_dir else `Null);
               ( "components",
                 `List
                   (List.map
                      (fun (c, users) -> `Assoc [ ("name", `String c); ("pages", strs users) ])
                      plan.components) );
               ("moved", `Int (List.length plan.moves));
               ("removed", strs plan.removes);
               ("kept", strs plan.kept);
               ("dropped", strs plan.dropped);
               ("compared", `Int proof.compared);
               ("unverified", strs proof.unverified);
             ]
           ~next)
