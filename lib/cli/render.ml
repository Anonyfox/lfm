open Lfm_base
module T = Lfm_tty.Tty

let indent = "       "

(* Paths under the working folder print relative to it: shorter for people, fewer tokens for agents. *)
let relative f =
  let cwd = Sys.getcwd () ^ "/" in
  let n = String.length cwd in
  if String.length f > n && String.sub f 0 n = cwd then String.sub f n (String.length f - n)
  else if String.length f > 2 && String.sub f 0 2 = "./" then String.sub f 2 (String.length f - 2)
  else f

let loc_text caps (l : Diagnostic.location) =
  let txt = Printf.sprintf "%s:%d" (relative l.file) l.line in
  T.link caps
    ~url:("file://" ^ (if Filename.is_relative l.file then Sys.getcwd () ^ "/" else "") ^ l.file)
    txt

(* Findings with the same severity, rule and message collapse into one entry with a count. *)
let groups findings =
  let tbl = Hashtbl.create 16 and order = ref [] in
  List.iter
    (fun (d : Diagnostic.t) ->
      let k = (d.severity, Rule_id.to_string d.rule, d.message) in
      match Hashtbl.find_opt tbl k with
      | Some l -> Hashtbl.replace tbl k (d :: l)
      | None ->
          Hashtbl.add tbl k [ d ];
          order := k :: !order)
    findings;
  List.rev_map (fun k -> List.rev (Hashtbl.find tbl k)) !order

let finding caps (ds : Diagnostic.t list) =
  let d = List.hd ds and n = List.length ds in
  let sev =
    match d.severity with
    | Severity.Error -> T.styled caps T.Red "error"
    | Severity.Warning -> T.styled caps T.Yellow "warn "
  in
  let where =
    match d.location with
    | Some l when n > 1 -> Printf.sprintf "%s and %d more" (loc_text caps l) (n - 1)
    | Some l -> loc_text caps l
    | None when n > 1 -> Printf.sprintf "×%d" n
    | None -> ""
  in
  Printf.sprintf "%s  %s%s\n%s%s\n%s%s  %s\n" sev
    (T.styled caps T.Bold (Rule_id.to_string d.rule))
    (if where = "" then "" else "  " ^ where)
    indent d.message indent (T.styled caps T.Dim "fix") d.fix

let report caps (r : Report.t) =
  let b = Buffer.create 512 in
  Option.iter (fun h -> Buffer.add_string b (h ^ "\n\n")) r.headline;
  (* Errors first, always in full; then warnings. *)
  let errs, warns =
    List.partition (fun (d : Diagnostic.t) -> d.severity = Severity.Error) r.findings
  in
  List.iter (fun g -> Buffer.add_string b (finding caps g ^ "\n")) (groups errs @ groups warns);
  Buffer.add_string b (T.styled caps T.Bold "next" ^ "  " ^ r.next ^ "\n");
  Buffer.contents b

let help caps (c : Spec.command) =
  let b = Buffer.create 512 in
  Printf.bprintf b "%s\n\n%s\n" (T.styled caps T.Bold (Spec.usage c)) c.summary;
  if c.doc <> "" then Printf.bprintf b "\n%s\n" c.doc;
  let rows =
    List.map (fun (a, d) -> (a, d)) c.actions
    @ List.map (fun (p : Spec.positional) -> (p.pname, p.doc)) c.positionals
    @ List.map
        (fun (f : Spec.flag) ->
          (("--" ^ f.long ^ match f.value with Some v -> " " ^ v | None -> ""), f.doc))
        c.flags
  in
  let w = List.fold_left (fun m (k, _) -> max m (String.length k)) 0 rows in
  if rows <> [] then Buffer.add_char b '\n';
  List.iter (fun (k, d) -> Printf.bprintf b "  %-*s  %s\n" w k d) rows;
  Buffer.contents b

let guide caps =
  let h s = if caps.T.color then T.styled caps T.Bold s else "## " ^ s in
  let b = Buffer.create 2048 in
  Printf.bprintf b "%s\n\n" (if caps.T.color then T.styled caps T.Bold "lfm" else "# lfm");
  Buffer.add_string b
    "lfm compiles agent-built landing pages, sites and the deliverables they sell into static \
     output, and refuses pages that are broken, slow, inaccessible, invisible to search or \
     generic.\n\n";
  Printf.bprintf b "%s\n\n" (h "The process");
  Buffer.add_string b
    "1. Research: real buyer voices and competitor pages into research/ (lfm skills research).\n\
     2. Concept: concept.md, every decision cited to the research (lfm skills design).\n\
     3. Implementation: page.html, page.css, page.js, until lfm compile is clean (lfm skills \
     implementation).\n\n";
  Printf.bprintf b "%s\n\n" (h "Commands");
  let w =
    List.fold_left (fun m (c : Spec.command) -> max m (String.length c.name)) 0 Spec.commands
  in
  List.iter
    (fun (c : Spec.command) -> Printf.bprintf b "  lfm %-*s  %s\n" w c.name c.summary)
    Spec.commands;
  Buffer.add_string b
    "\n\
     Every command takes --json and --help. Exit codes: 0 clean, 1 errors, 2 a command-line mistake.\n";
  Buffer.contents b

let%test "repeated findings collapse into one entry" =
  let d f : Diagnostic.t =
    {
      rule = Rule_id.v "design.arrows";
      severity = Warning;
      location = Some { file = f; line = 3; column = 1 };
      message = "m";
      fix = "x";
    }
  in
  let out =
    report T.plain
      { command = "compile"; headline = None; findings = [ d "a"; d "b"; d "c" ]; next = "n" }
  in
  let count sub =
    let n = ref 0 and ls = String.length sub in
    for i = 0 to String.length out - ls do
      if String.sub out i ls = sub then incr n
    done;
    !n
  in
  count "design.arrows" = 1 && count "a:3 and 2 more" = 1
