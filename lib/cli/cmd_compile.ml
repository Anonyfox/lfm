open Lfm_base
open Output

let plural = Lfm_base.Human.plural

(* Look for a running site before discovery. A live site answers once, even
   when several of its pages were named. Cold targets still merge their scopes. *)
let compile ~par ~on_wait targets =
  let module C = Lfm_compile.Compile in
  let module A = Lfm_agent in
  let groups = Hashtbl.create 4 in
  let entries =
    List.filter_map
      (fun target ->
        match A.Hook.root_of target with
        | None -> Some (None, ref [ target ])
        | Some root -> (
            match Hashtbl.find_opt groups root with
            | Some group ->
                group := target :: !group;
                None
            | None ->
                let group = ref [ target ] in
                Hashtbl.add groups root group;
                Some (Some root, group)))
      targets
  in
  List.fold_left
    (fun acc (root, group) ->
      C.add acc
        (match Option.bind root A.Service.remote with
        | Some s -> s
        | None -> C.targets ~par ~on_wait ~around:A.Service.around (List.rev !group)))
    C.no_work entries

(* lfm compile [target…]: every page under the targets, rendered in memory; published only when clean. *)
let run ~json (p : Args.parsed) =
  (* Per-page work spreads over every core (section 10); the result is the same either way. *)
  Lfm_par.run @@ fun par ->
  let t0 = Unix.gettimeofday () in
  let targets = match p.positionals with [] -> [ "." ] | l -> l in
  (* People see the wait as it happens; JSON says so in the one report. *)
  let waited = ref false in
  let s =
    compile ~par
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
    Printf.sprintf "compiled %s%s in %.0f ms · %s · %s" (plural s.pages "page")
      (match s.deliverables with [] -> "" | l -> " · " ^ plural (List.length l) "deliverable")
      ((Unix.gettimeofday () -. t0) *. 1000.)
      (plural e "error") (plural w "warning")
    (* Encode work appears only when it happened (6.4). *)
    ^ (if s.encoded = 0 then ""
       else Printf.sprintf " · encoded %s, %.1f s" (plural s.encoded "image file") s.encode_seconds)
    (* Loading hints lfm wrote, when it wrote any: a repair the report shows. *)
    ^ (if s.hinted = 0 then "" else Printf.sprintf " · hinted %s" (plural s.hinted "image"))
    ^ (if s.sized = 0 then "" else Printf.sprintf " · sized %s" (plural s.sized "image"))
    ^
    if s.critical = 0 then ""
    else Printf.sprintf " · critical CSS for %s" (plural s.critical "page")
  in
  let step = Lfm_compile.Compile.next s in
  let next = step.text in
  let r =
    {
      r with
      data =
        (r.data
        @ [
            ("step", Lfm_compile.Compile.next_json step);
            ( "deliverables",
              `List
                (List.map
                   (fun ({ kind; name; editions; folder; public; _ } :
                          Lfm_compile.Build.deliverable) ->
                     `Assoc
                       [
                         ("kind", `String kind);
                         ("name", `String name);
                         ("public", match public with Some a -> `String a | None -> `Null);
                         ( "folder",
                           match folder with Some f -> `String (Render.relative f) | None -> `Null
                         );
                         ( "editions",
                           `List
                             (List.map
                                (fun (label, n) ->
                                  `Assoc
                                    [
                                      ("label", `String label);
                                      ( (match kind with
                                        | "spreadsheet" -> "formulas"
                                        | "document" -> "documents"
                                        | "deck" -> "slides"
                                        | "bundle" -> "files"
                                        | _ -> "pages"),
                                        `Int n );
                                    ])
                                editions) );
                       ])
                   s.deliverables) );
            ("hinted", `Int s.hinted);
            ("sized", `Int s.sized);
            ("critical", `Int s.critical);
            ("lighthouse", Lfm_compile.Compile.lighthouse_json s.pages_seen);
            ("reasons", Lfm_compile.Compile.reasons_json s.pages_seen);
          ]
        @
        if s.briefs = [] then []
        else
          [ ("briefs", `List (List.map (fun (b : Lfm_compile.Compile.brief) -> b.data) s.briefs)) ]
        );
    }
  in
  (* Skill copies an older lfm wrote: told once per folder and version, always in --json. *)
  let copies = Lfm_skills.Skills.find ~version:Version.current (Sys.getcwd ()) in
  let skill_notes = Lfm_skills.Skills.outdated_notes ~show:Render.relative copies in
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
        (Digest.to_hex (Digest.string (real ^ "\000" ^ Version.current)))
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
    match Lfm_compile.Compile.pending s with
    | Some (`Page b) when strict ->
        let module B = Lfm_compile.Brief in
        [
          Printf.sprintf "not done: %s is still in the %s phase"
            (if b.path = "/" && List.length s.briefs <= 1 then "the page" else b.path)
            (B.phase_name b.phase);
        ]
    | Some (`Deliverable kind) when strict ->
        [ Printf.sprintf "not done: the %s is still being made" kind ]
    | _ -> []
  in
  let lighthouse =
    Option.to_list (Lfm_compile.Compile.lighthouse_line s.pages_seen)
    @ Option.to_list (Lfm_compile.Compile.reasons_line s.pages_seen)
  in
  (* Each deliverable with its editions' pages: what the build made, findings or not. *)
  let made =
    List.map
      (fun ({ kind; name; editions; folder; public; _ } : Lfm_compile.Build.deliverable) ->
        Printf.sprintf "%s  %s%s%s%s" kind name
          (match (kind, editions) with
          | "book", [ (_, written); (_, total) ] ->
              Printf.sprintf " · %d of %d chapters written" written total
          | "spreadsheet", ((_, formulas) :: _ as files) ->
              Printf.sprintf " · %s · %s" (plural formulas "formula")
                (String.concat ", " (List.map fst files))
          | "document", ((_, documents) :: _ as zips) ->
              Printf.sprintf " · %s · %s" (plural documents "document")
                (String.concat ", " (List.map fst zips))
          | "paper", [ (pdf, pages) ] -> Printf.sprintf " · %s · %s" (plural pages "page") pdf
          | "bundle", units ->
              Printf.sprintf " · holds %s · %s"
                (String.concat ", " (List.map fst units))
                (plural (List.fold_left (fun n (_, k) -> n + k) 0 units) "file")
          | "deck", ((_, slides) :: _ as zips) ->
              Printf.sprintf " · %s · %s" (plural slides "slide")
                (String.concat ", " (List.map fst zips))
          | _ ->
              String.concat ""
                (List.map
                   (fun (label, pages) -> Printf.sprintf " · %s %s" label (plural pages "page"))
                   editions))
          (match public with Some a -> " · free at " ^ a | None -> "")
          (match folder with
          | Some f when s.published = [] ->
              " · goes to " ^ Render.relative f ^ "/ once the compile is clean"
          | Some f -> " · " ^ Render.relative f ^ "/"
          | None -> ""))
      s.deliverables
  in
  let body = lines (lighthouse @ made @ held @ unhooked @ shown_notes) in
  let r =
    if unhooked = [] then r
    else { r with data = r.data @ [ ("hooks", `List (List.map (fun l -> `String l) unhooked)) ] }
  in
  let r = match held with [ h ] -> { r with data = r.data @ [ ("held", `String h) ] } | _ -> r in
  let code = print_report ~body ~json ~strict { r with headline = Some headline; next } in
  if code = 0 && held <> [] then 1 else code
