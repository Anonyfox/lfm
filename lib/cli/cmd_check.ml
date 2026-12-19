open Lfm_base
open Output

let plural = Lfm_base.Human.plural

(* lfm check <target>: any built page or site, paired with its source when it has one. *)
let rec run ~json (p : Args.parsed) =
  match Option.map Intensity.of_string (Args.value p Spec.intensity) with
  | Some None ->
      print_report ~json ~strict:false
        (Report.make "check"
           ~findings:
             [
               Rule.report Cli_rules.usage "--intensity is restrained, balanced or immersive."
                 ~fix:"Write --intensity immersive to judge the pages as immersive pages.";
             ]
           ~next:"fix the command line and run it again")
  | level -> (
      match Option.map Rule_select.parse (Args.value p Spec.rules) with
      | Some (Error findings) ->
          print_report ~json ~strict:false
            (Report.make "check" ~findings ~next:"fix the command line and run it again")
      | Some (Ok select) -> checked ~json ?intensity:(Option.join level) ~select p
      | None -> checked ~json ?intensity:(Option.join level) p)

and checked ~json ?intensity ?select (p : Args.parsed) =
  Lfm_par.run @@ fun par ->
  let t0 = Unix.gettimeofday () in
  let target = match p.positionals with [ t ] -> t | _ -> "." in
  let value = Args.value p in
  let s =
    Lfm_compile.Inspect.run ~par ?origin:(value Spec.origin) ?source:(value Spec.source)
      ?lang:(value Spec.lang) ?intensity target
  in
  (* A narrowed check says what it left out, so it never reads as the whole verdict. *)
  let s =
    match select with
    | None -> s
    | Some t ->
        let findings, left = Rule_select.apply t s.findings in
        { s with findings; skipped = s.skipped @ left }
  in
  let verdicts = Lfm_compile.Inspect.verdicts s in
  let r =
    Report.make "check" ~findings:s.findings
      ~data:
        ([
           ("target", `String s.target);
           ("pages", `Int s.pages);
           (* Each page's own count: a tool reads one run, not one run per page. *)
           ( "verdicts",
             `List
               (List.map
                  (fun (v : Lfm_compile.Inspect.verdict) ->
                    `Assoc
                      [
                        ("page", `String v.file);
                        ("errors", `Int v.errors);
                        ("warnings", `Int v.warnings);
                      ])
                  verdicts) );
         ]
        @ (match s.source with Some src -> [ ("source", `String src) ] | None -> [])
        @ (if s.pages_seen = [] then []
           else
             [
               ("lighthouse", Lfm_compile.Compile.lighthouse_json s.pages_seen);
               ("reasons", Lfm_compile.Compile.reasons_json s.pages_seen);
             ])
        @
        if s.skipped = [] then []
        else [ ("skipped", `Assoc (List.map (fun (rule, why) -> (rule, `String why)) s.skipped)) ])
      ~next:""
  in
  let e = Report.errors r and w = Report.warnings r in
  let failing =
    List.length (List.filter (fun (v : Lfm_compile.Inspect.verdict) -> v.errors > 0) verdicts)
  in
  let headline =
    Printf.sprintf "checked %s of %s in %.0f ms%s · %s · %s%s"
      (if Lfm_compile.Inspect.text_target s.target then "the text" else plural s.pages "page")
      (Render.relative s.target)
      ((Unix.gettimeofday () -. t0) *. 1000.)
      (match s.source with Some src -> " against its source " ^ Render.relative src | None -> "")
      (plural e "error") (plural w "warning")
      (if failing = 0 || List.length verdicts < 2 then ""
       else Printf.sprintf " · %s with errors" (plural failing "page"))
  in
  let lighthouse =
    match
      List.filter_map Fun.id
        [
          Lfm_compile.Compile.lighthouse_line s.pages_seen;
          Lfm_compile.Compile.reasons_line s.pages_seen;
        ]
    with
    | [] -> None
    | l -> Some (String.concat "\n" l)
  in
  let body =
    if s.skipped = [] && lighthouse = None then None
    else
      Some
        (fun _ ->
          (match lighthouse with Some l -> l ^ "\n" | None -> "")
          ^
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
