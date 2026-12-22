open Lfm_base
open Output

let plural = Lfm_base.Human.plural

module Kind = Lfm_deliver.Kind

let editions_text (kind : Kind.t) editions =
  let count n = plural n (Kind.unit_name kind) in
  let labels = String.concat ", " (List.map fst editions) in
  match (kind, editions) with
  | Book, [ (_, written); (_, total) ] ->
      Printf.sprintf " · %d of %d chapters written" written total
  | (Spreadsheet | Document | Deck), (_, n) :: _ -> Printf.sprintf " · %s · %s" (count n) labels
  | Paper, [ (pdf, pages) ] -> Printf.sprintf " · %s · %s" (count pages) pdf
  | Bundle, units ->
      Printf.sprintf " · holds %s · %s" labels
        (count (List.fold_left (fun n (_, k) -> n + k) 0 units))
  | (Spreadsheet | Document | Deck), [] -> ""
  | (Book | Paper | Printable), _ ->
      String.concat ""
        (List.map (fun (label, pages) -> Printf.sprintf " · %s %s" label (count pages)) editions)

(* Look for a running site before discovery. A live site answers once, even
   when several of its pages were named. Cold targets still merge their scopes. *)
let compile ?profile ~par ~manifest ~on_wait targets =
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
        (* A running dev serves the plain build: a profile always compiles here. *)
        (match
           if profile <> None then None
           else Option.bind root (A.Service.remote ~targets:(List.rev !group) ~manifest)
         with
        | Some s -> s
        | None ->
            C.targets ~par ~manifest ?profile ~on_wait ~around:(A.Service.around ~par)
              (List.rev !group)))
    C.no_work entries

(* lfm compile [target…]: every page under the targets, rendered in memory; published only when clean. *)
let run ~json (p : Args.parsed) =
  (* Per-page work spreads over every core (section 10); the result is the same either way. *)
  Lfm_par.run @@ fun par ->
  let t0 = Unix.gettimeofday () in
  let targets =
    match p.positionals with
    | [] -> [ Option.value ~default:"." (Lfm_agent.Hook.root_of ".") ]
    | l -> l
  in
  (* People see the wait as it happens; JSON says so in the one report. *)
  let waited = ref false in
  let profile, bad_profile = Output.profile p in
  let s =
    if bad_profile <> [] then { Lfm_compile.Compile.no_work with findings = bad_profile }
    else
      (* The deployment manifest is read only for JSON: the human report and the dev loop never pay. *)
      compile ?profile ~par ~manifest:json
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
    ^ (if s.critical = 0 then ""
       else Printf.sprintf " · critical CSS for %s" (plural s.critical "page"))
    ^ (if s.tagged = 0 then "" else Printf.sprintf " · tagged %s" (plural s.tagged "link"))
    ^ if s.feeds = 0 then "" else Printf.sprintf " · %s" (plural s.feeds "feed")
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
                         ("kind", `String (Kind.name kind));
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
                                      ("label", `String label); (Kind.unit_name kind ^ "s", `Int n);
                                    ])
                                editions) );
                       ])
                   s.deliverables) );
            ("hinted", `Int s.hinted);
            ("sized", `Int s.sized);
            ("critical", `Int s.critical);
            ("tagged", `Int s.tagged);
            ("feeds", `Int s.feeds);
            ("lighthouse", Lfm_compile.Compile.lighthouse_json s.pages_seen);
            ("reasons", Lfm_compile.Compile.reasons_json s.pages_seen);
            ( "files",
              `List
                (List.concat_map
                   (fun (dir, files) ->
                     List.map
                       (fun (f : Lfm_compile.Compile.file) ->
                         `Assoc
                           [
                             ("output", `String (Render.relative dir));
                             ("name", `String f.name);
                             ("bytes", `Int f.bytes);
                             ("sha256", `String f.sha256);
                           ])
                       files)
                   s.files) );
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
        Printf.sprintf "%s  %s%s%s%s" (Kind.name kind) name (editions_text kind editions)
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

let%test "the seven edition summaries keep their counts, wording and order" =
  let pair = [ ("a", 1); ("b", 2) ] in
  List.map (fun k -> editions_text k pair) Kind.all
  = [
      " · 1 of 2 chapters written";
      " · a 1 page · b 2 pages";
      " · a 1 page · b 2 pages";
      " · 1 formula · a, b";
      " · 1 document · a, b";
      " · 1 slide · a, b";
      " · holds a, b · 3 files";
    ]
  && editions_text Paper [ ("a.pdf", 2) ] = " · 2 pages · a.pdf"
