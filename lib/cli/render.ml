open Lfm_base
module T = Lfm_tty.Tty

let indent = "       "
let printable = T.printable

(* Paths under the working folder print relative to it: shorter for people, fewer tokens for agents. *)
let cwd = lazy (Sys.getcwd ())
let relative f = Lfm_base.Human.relative ~root:(Lazy.force cwd) f

(* A file:// URL for a path: every byte outside the unreserved set and "/" percent-encoded, so spaces,
   # and non-ASCII names link correctly. *)
let file_url path =
  let b = Buffer.create (String.length path + 8) in
  Buffer.add_string b "file://";
  String.iter
    (fun c ->
      match c with
      | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '.' | '_' | '~' | '/' -> Buffer.add_char b c
      | c -> Printf.bprintf b "%%%02X" (Char.code c))
    path;
  Buffer.contents b

let loc_text caps (l : Diagnostic.location) =
  let txt =
    printable
      (Lfm_base.Human.where ~root:(Lazy.force cwd)
         ?line:(Option.map (fun (p : Diagnostic.position) -> p.line) l.at)
         l.file)
  in
  T.link caps
    ~url:
      (file_url
         (if Filename.is_relative l.file then Filename.concat (Lazy.force cwd) l.file else l.file))
    txt

(* Findings with the same severity, rule, message and fix collapse into one entry with a count. A group
   is its first finding and how many share it, so it is never empty. *)
type group = { first : Diagnostic.t; mutable count : int }

let groups findings =
  let tbl = Hashtbl.create 16 and order = ref [] in
  List.iter
    (fun (d : Diagnostic.t) ->
      (* The fix too: the same message with another fix (another "Did you mean") is another entry. *)
      let k = (d.severity, Rule_id.to_string d.rule, d.message, d.fix) in
      match Hashtbl.find_opt tbl k with
      | Some g -> g.count <- g.count + 1
      | None ->
          let g = { first = d; count = 1 } in
          Hashtbl.add tbl k g;
          order := g :: !order)
    findings;
  List.rev !order

let finding caps { first = d; count = n } =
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
    indent (printable d.message) indent (T.styled caps T.Dim "fix") (printable d.fix)

let report ?body caps (r : Report.t) =
  let b = Buffer.create 512 in
  Option.iter (fun h -> Buffer.add_string b (printable h ^ "\n\n")) r.headline;
  (* A body with nothing to say adds no blank line. *)
  Option.iter
    (fun f ->
      match f caps with
      | "" -> ()
      | text ->
          Buffer.add_string b text;
          Buffer.add_char b '\n')
    body;
  (* Errors first, then warnings; repeated findings collapse into one entry with a count. *)
  let errs, warns =
    List.partition (fun (d : Diagnostic.t) -> d.severity = Severity.Error) r.findings
  in
  List.iter (fun g -> Buffer.add_string b (finding caps g ^ "\n")) (groups errs @ groups warns);
  Buffer.add_string b (T.styled caps T.Bold "next" ^ "  " ^ printable r.next ^ "\n");
  Buffer.contents b

let flag_key (f : Spec.flag) =
  (match f.short with Some c -> Printf.sprintf "-%c, " c | None -> "")
  ^ "--" ^ f.long
  ^ match f.value with Some v -> " " ^ v | None -> ""

let table b rows =
  let w = List.fold_left (fun m (k, _) -> max m (String.length k)) 0 rows in
  if rows <> [] then Buffer.add_char b '\n';
  List.iter (fun (k, d) -> Printf.bprintf b "  %-*s  %s\n" w k d) rows

let action_help caps (c : Spec.command) (a : Spec.action) =
  let b = Buffer.create 512 in
  Printf.bprintf b "%s\n\n%s\n" (T.styled caps T.Bold (Spec.action_usage c a)) a.adoc;
  if a.ahelp <> "" then Printf.bprintf b "\n%s\n" a.ahelp;
  table b
    (List.map (fun (p : Spec.positional) -> (p.pname, p.doc)) a.args
    @ List.map (fun (f : Spec.flag) -> (flag_key f, f.doc)) (a.aflags @ c.flags));
  if a.examples <> [] then (
    Printf.bprintf b "\n%s\n" (T.styled caps T.Bold "Examples");
    List.iter (fun e -> Printf.bprintf b "  %s\n" e) a.examples);
  Buffer.contents b

let help ?action caps (c : Spec.command) =
  match action with
  | Some a -> action_help caps c a
  | None when Spec.battery c ->
      let b = Buffer.create 512 in
      Printf.bprintf b "%s\n\n%s\n" (T.styled caps T.Bold (Spec.usage c)) c.summary;
      table b (List.map (fun (a : Spec.action) -> (a.word, a.adoc)) c.actions);
      Printf.bprintf b "\n%s\n" c.doc;
      (match c.actions with
      | a :: _ -> (
          match a.examples with
          | e :: _ -> Printf.bprintf b "\n%s\n  %s\n" (T.styled caps T.Bold "Example") e
          | [] -> ())
      | [] -> ());
      Buffer.contents b
  | None ->
      let b = Buffer.create 512 in
      Printf.bprintf b "%s\n\n%s\n" (T.styled caps T.Bold (Spec.usage c)) c.summary;
      if c.doc <> "" then Printf.bprintf b "\n%s\n" c.doc;
      let rows =
        List.map (fun (a : Spec.action) -> (a.word, a.adoc)) c.actions
        @ List.map
            (fun (p : Spec.positional) -> (p.pname, p.doc))
            (c.positionals @ List.concat_map (fun (a : Spec.action) -> a.args) c.actions)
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
    "1. Research: real buyer voices and competitor pages into research/, a site's shared ones into \
     _research/ (lfm skills research).\n\
     2. Design: concept.md, every decision cited to the research (lfm skills design).\n\
     3. Implementation: page.html, page.css, page.js, until lfm reports 0 errors and 0 warnings \
     (lfm skills implementation).\n\n\
     A page is done when the next step says deploy; research and concept rules cannot be switched \
     off.\n\n\
     Several pages make a site (lfm skills site). lfm skills install puts every skill where your \
     agent loads them and hooks it, so each edit answers with what changed and the next step.\n\n";
  Printf.bprintf b "%s\n\n" (h "Commands");
  let w =
    List.fold_left (fun m (c : Spec.command) -> max m (String.length c.name)) 0 Spec.commands
  in
  List.iter
    (fun (c : Spec.command) -> Printf.bprintf b "  lfm %-*s  %s\n" w c.name c.summary)
    Spec.commands;
  Buffer.add_string b
    "\n\
     Every command takes --json and --help. Exit codes: 0 clean, 1 errors, 2 a command-line \
     mistake, 3 lfm itself failed.\n";
  Buffer.contents b

let%test "repeated findings collapse into one entry" =
  let d f = Rule.at_level Warning Cli_rules.usage ~at:(Diagnostic.file ~line:3 f) "m" ~fix:"x" in
  let out = report T.plain (Report.make "compile" ~findings:[ d "a"; d "b"; d "c" ] ~next:"n") in
  let count sub =
    List.length (String.split_on_char '\n' out |> List.filter (fun l -> Text.contains l sub))
  in
  count "lfm.usage" = 1 && count "a:3 and 2 more" = 1

let%test "file links are percent-encoded" =
  file_url "/a b/#c/\xc3\xa4.html" = "file:///a%20b/%23c/%C3%A4.html"

let%test "control characters from outside never reach the terminal" =
  printable "a\027[31mb\nc\007\127" = "a?[31mb\nc??"
  && printable "x\xc2\x9b31m \x9b caf\xc3\xa9" = "x?31m ? caf\xc3\xa9"
  && printable "plain" == "plain"
  &&
  let r =
    Report.make "x"
      ~findings:[ Rule.report Cli_rules.usage "bad \027]0;title\007 name" ~fix:"fix \027[2J" ]
      ~next:"n"
  in
  not (String.contains (report T.plain r) '\027')
