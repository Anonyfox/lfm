open Lfm_base
module C = Lfm_concept.Concept

type planned = { key : string; job : string; langs : string list; line : int }

type t = {
  name : string;
  buyer : string;
  promise : string;
  decks : planned list;
  look : Lfm_office.Theme.look;
  look_line : int;
}

let file = "concept.md"

let specs =
  [
    { C.name = "Buyer"; optional = false };
    { name = "Promise"; optional = false };
    { name = "Decks"; optional = false };
    { name = "Look"; optional = false };
    { name = "Changelog"; optional = true };
  ]

let columns = [ "Deck"; "Job" ]

(* The optional third column: the languages a deck is written in, when not all. *)
let with_langs = columns @ [ "Languages" ]

(* A deck's file name: lowercase letters, digits and hyphens, starting with a letter or digit. *)
let key_ok k =
  k <> ""
  && (match k.[0] with 'a' .. 'z' | '0' .. '9' -> true | _ -> false)
  && String.for_all (function 'a' .. 'z' | '0' .. '9' | '-' -> true | _ -> false) k

let read text =
  let out = ref [] in
  let add line message fix = out := (max 1 line, message, fix) :: !out in
  let doc, problems, last =
    C.parse_format ~heading:"# Decks: " ~what:"<product name>" ~specs ~file text
  in
  List.iter (fun (p : Lfm_research.Md.problem) -> add p.line p.message p.hint) problems;
  List.iter
    (fun (s : C.spec) ->
      if (not s.optional) && C.find doc s.name = None then
        add last
          ("Missing section " ^ s.name ^ ".")
          "Write every section; the decks are written against it.")
    specs;
  let section name =
    match C.find doc name with
    | None -> ""
    | Some s ->
        String.concat " "
          (List.filter_map
             (fun (l : C.line) ->
               let t = String.trim l.text in
               if String.starts_with ~prefix:"-" t then None else Some t)
             s.lines)
  in
  (match C.find doc "Buyer" with
  | Some s
    when not
           (List.exists
              (fun (l : C.line) ->
                let t = String.lowercase_ascii (String.trim l.text) in
                let i = ref 0 in
                while !i < String.length t && (t.[!i] = '-' || t.[!i] = '*' || t.[!i] = ' ') do
                  incr i
                done;
                String.starts_with ~prefix:"not for:" (String.sub t !i (String.length t - !i)))
              s.lines) ->
      add s.line "Buyer has no \"Not for:\" line."
        "Say who these decks are not for; it keeps them few and the listing honest."
  | _ -> ());
  let decks =
    match C.find doc "Decks" with
    | None -> []
    | Some s ->
        let rows, header =
          match C.table s with_langs with rows, true -> (rows, true) | _ -> C.table s columns
        in
        if not header then
          add s.line
            ("Decks needs a table with the columns " ^ String.concat " | " columns ^ ".")
            "Plan every deck as one row: its file name without .md and what the buyer does with it.";
        let seen = Hashtbl.create 8 in
        List.filter_map
          (fun (row : C.row) ->
            let cells =
              match row.cells with
              | [ d; job ] -> Some (d, job, "")
              | [ d; job; l ] -> Some (d, job, l)
              | _ -> None
            in
            match cells with
            | Some (d, job, langs) ->
                let key =
                  let t = String.trim d in
                  let n = String.length t in
                  if n >= 2 && t.[0] = '`' && t.[n - 1] = '`' then String.sub t 1 (n - 2) else t
                in
                let job = String.trim job in
                if not (key_ok key) then
                  add row.rn
                    (Printf.sprintf
                       "Deck %s is not a file name of lowercase letters, digits and hyphens."
                       (Text.quote key))
                    "Name it as its Markdown file, such as briefing for en/briefing.md."
                else if Hashtbl.mem seen key then
                  add row.rn
                    (Printf.sprintf "Deck %s is planned twice." (Text.quote key))
                    "Plan each deck once.";
                Hashtbl.replace seen key ();
                if List.length (Text.words job) < 3 then
                  add row.rn
                    (Printf.sprintf "Deck %s has no job." (Text.quote key))
                    "Say what the buyer does with this deck: present it, run it, teach it.";
                let langs =
                  String.split_on_char ',' langs
                  |> List.map (fun l -> String.lowercase_ascii (String.trim l))
                  |> List.filter (( <> ) "")
                in
                Some { key; job; langs; line = row.rn }
            | None ->
                add row.rn
                  (Printf.sprintf "Decks row has %d cells; the table has 2 or 3 columns."
                     (List.length row.cells))
                  "Fill Deck and Job, and Languages when the deck is not in every language.";
                None)
          rows
  in
  let look_section = C.find doc "Look" in
  let look, look_problems = Lfm_office.Theme.parse_look look_section in
  List.iter (fun (p : Lfm_office.Theme.problem) -> add p.line p.message p.hint) look_problems;
  (* A slide sets its own spacing and takes no ornament: these lines would change nothing. *)
  Option.iter
    (fun s ->
      List.filter_map
        (fun (label, why) ->
          Option.map
            (fun (_, line) ->
              ( line,
                Printf.sprintf "Look's \"%s:\" does nothing on a deck." label,
                "Leave it out; " ^ why ))
            (C.field s label))
        [
          ("Paragraphs", "slides separate paragraphs by space, never by an indent.");
          ("Line height", "slides set PowerPoint's single line, so text fits its box in every app.");
          ("Ornament", "a slide break is the deck's only divider.");
        ]
      |> List.sort compare
      |> List.iter (fun (line, m, fix) -> add line m fix))
    look_section;
  ( {
      name = String.trim doc.title;
      buyer = section "Buyer";
      promise = section "Promise";
      decks;
      look;
      look_line = (match look_section with Some s -> s.line | None -> 1);
    },
    List.rev !out )

let%fixture concept ?(decks = "| briefing | Present the yearly fire safety briefing |") ?(look = "")
    () =
  String.concat "\n"
    [
      "# Decks: Fire Safety Briefing";
      "## Buyer";
      "Owners of small bakeries who brief their staff once a year.";
      "- Not for: companies with a safety officer.";
      "## Promise";
      "A complete yearly briefing in one evening.";
      "## Decks";
      "| Deck | Job |";
      "| --- | --- |";
      decks;
      "## Look";
      "Text font: Lora";
      "Accent: #9C3B22";
      look;
    ]

let%test "a plain concept reads with no problems, its decks and look in order" =
  let p, problems = read (concept ()) in
  problems = [] && p.name = "Fire Safety Briefing"
  && List.map (fun d -> d.key) p.decks = [ "briefing" ]
  && p.look.text_font = "Lora" && p.look_line = 11

let%test "bad keys, doubles and jobs without words are found at their rows, with Go's messages" =
  let _, problems =
    read
      (concept
         ~decks:
           "| Briefing | Present it |\n| quiz | Run the quiz night |\n| quiz | Again the same |"
         ())
  in
  List.map (fun (l, m, _) -> (l, m)) problems
  = [
      (10, "Deck \"Briefing\" is not a file name of lowercase letters, digits and hyphens.");
      (10, "Deck \"Briefing\" has no job.");
      (12, "Deck \"quiz\" is planned twice.");
    ]

let%test "a Buyer without Not for and a Decks section without its table are reported" =
  let _, problems =
    read
      (Text.replace_all ~sub:"- Not for: companies with a safety officer.\n" ~by:""
         (concept ~decks:"" ())
      |> Text.replace_all ~sub:"| Deck | Job |\n| --- | --- |\n" ~by:"Some decks.\n")
  in
  List.map (fun (_, m, _) -> m) problems
  = [ "Buyer has no \"Not for:\" line."; "Decks needs a table with the columns Deck | Job." ]

let%test "a Languages column limits a deck to some languages; empty means all" =
  let p, problems =
    read
      (concept
         ~decks:
           "| unterweisung | Brief German staff by DGUV rules | de |\n\
            | quiz | Run the quiz night | |"
         ()
      |> Text.replace_all ~sub:"| Deck | Job |\n| --- | --- |"
           ~by:"| Deck | Job | Languages |\n| --- | --- | --- |")
  in
  problems = []
  && List.map (fun d -> (d.key, d.langs)) p.decks = [ ("unterweisung", [ "de" ]); ("quiz", []) ]

let%test "Look lines a deck does not use are reported at their lines; the rest read as documents" =
  let p, problems =
    read
      (concept ~look:"Line height: 1.45\nOrnament: ❦\nHeadings: regular\nParagraphs: indented" ())
  in
  List.map (fun (l, m, _) -> (l, m)) problems
  = [
      (14, "Look's \"Line height:\" does nothing on a deck.");
      (15, "Look's \"Ornament:\" does nothing on a deck.");
      (17, "Look's \"Paragraphs:\" does nothing on a deck.");
    ]
  && p.look.headings = "regular"

let%test "the briefing's concept reads with only its two unused Look lines" =
  match Lfm_base.Fs.read "testdata/briefing/concept.md" with
  | None -> false
  | Some text ->
      let p, problems = read text in
      List.map (fun (_, m, _) -> m) problems
      = [
          "Look's \"Line height:\" does nothing on a deck.";
          "Look's \"Ornament:\" does nothing on a deck.";
        ]
      && List.map (fun d -> d.key) p.decks = [ "briefing" ]
