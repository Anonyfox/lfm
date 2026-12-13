open Lfm_base
module C = Lfm_concept.Concept

type kind = Empirical | Review | Systematic_review | Position | Whitepaper

let kinds =
  [
    ("empirical", Empirical);
    ("review", Review);
    ("systematic-review", Systematic_review);
    ("position", Position);
    ("whitepaper", Whitepaper);
  ]

let kind_name k = fst (List.find (fun (_, k') -> k' = k) kinds)

let noun = function
  | Whitepaper -> "whitepaper"
  | Systematic_review -> "systematic review"
  | k -> kind_name k ^ " paper"

(* What a paper of each kind runs to: the body's words and the references it cites, as journals
   of the field publish them; and how far a section may stray from its Outline row, as a book's
   chapter from its plan. *)
let min_words = function
  | Empirical -> 3000
  | Review -> 4000
  | Systematic_review -> 4000
  | Position -> 2500
  | Whitepaper -> 2500

let min_references = function
  | Empirical -> 15
  | Review -> 30
  | Systematic_review -> 20
  | Position -> 12
  | Whitepaper -> 10

let tolerance = 0.4

type section = { title : string; argument : string; words : int; line : int }

type t = {
  name : string;
  thesis : string;
  kind : kind option;
  outline : section list;
  evidence : string;
  look : Lfm_office.Theme.look;
  look_line : int;
}

let file = "concept.md"

let specs =
  [
    { C.name = "Thesis"; optional = false };
    { name = "Kind"; optional = false };
    { name = "Outline"; optional = false };
    { name = "Evidence"; optional = false };
    { name = "Look"; optional = false };
    { name = "Changelog"; optional = true };
  ]

let columns = [ "Section"; "Argument"; "Words" ]

(* "1,200", "1200" or "~1200" words. *)
let count s =
  let s = String.trim s in
  let s = if String.starts_with ~prefix:"~" s then String.sub s 1 (String.length s - 1) else s in
  let digits = String.concat "" (String.split_on_char ',' (String.trim s)) in
  if
    digits <> ""
    && String.for_all (fun c -> c >= '0' && c <= '9') digits
    && String.length digits < 7
  then Some (int_of_string digits)
  else None

let read text =
  let out = ref [] in
  let add line message fix = out := (max 1 line, message, fix) :: !out in
  let doc, problems, last =
    C.parse_format ~heading:"# Paper: " ~what:"<working title>" ~specs ~file text
  in
  List.iter (fun (p : Lfm_research.Md.problem) -> add p.line p.message p.hint) problems;
  List.iter
    (fun (s : C.spec) ->
      if (not s.optional) && C.find doc s.name = None then
        add last
          ("Missing section " ^ s.name ^ ".")
          "Write every section; the paper is written against it.")
    specs;
  let section name =
    match C.find doc name with
    | None -> ""
    | Some s -> String.concat " " (List.map (fun (l : C.line) -> String.trim l.text) s.lines)
  in
  let thesis = section "Thesis" in
  (match C.find doc "Thesis" with
  | Some s when List.length (Text.words thesis) < 12 ->
      add s.line "Thesis states no claim."
        "Write the claim the paper argues in one paragraph: what is true, for whom, and why it \
         matters."
  | _ -> ());
  let kind =
    match C.find doc "Kind" with
    | None -> None
    | Some s -> (
        let word = String.lowercase_ascii (String.trim (section "Kind")) in
        let word =
          if String.starts_with ~prefix:"- " word then
            String.trim (String.sub word 2 (String.length word - 2))
          else word
        in
        match List.assoc_opt word kinds with
        | Some k -> Some k
        | None ->
            add s.line
              (Printf.sprintf "Kind %s is none lfm knows." (Text.quote word))
              ("Write one of "
              ^ String.concat ", " (List.map fst kinds)
              ^ "; it decides the sections the paper needs.");
            None)
  in
  let outline =
    match C.find doc "Outline" with
    | None -> []
    | Some s ->
        let rows, header = C.table s columns in
        if not header then
          add s.line
            ("Outline needs a table with the columns " ^ String.concat " | " columns ^ ".")
            "Plan every section as one row, in order: its heading, the argument it makes and its \
             words.";
        List.filter_map
          (fun (row : C.row) ->
            match row.cells with
            | [ title; argument; words ] -> (
                let title = String.trim title and argument = String.trim argument in
                if title = "" then
                  add row.rn "An Outline row has no section." "Name the section as its heading.";
                if List.length (Text.words argument) < 3 then
                  add row.rn
                    (Printf.sprintf "Section %s has no argument." (Text.quote title))
                    "Say what the section shows or claims, so it is written against it.";
                match count words with
                | Some w when w > 0 -> Some { title; argument; words = w; line = row.rn }
                | _ ->
                    add row.rn
                      (Printf.sprintf "Section %s has no word count." (Text.quote title))
                      "Write its planned length as a whole number of words.";
                    Some { title; argument; words = 0; line = row.rn })
            | cells ->
                add row.rn
                  (Printf.sprintf "Outline row has %d cells; the table has 3 columns."
                     (List.length cells))
                  "Fill Section, Argument and Words.";
                None)
          rows
  in
  let evidence = section "Evidence" in
  (match C.find doc "Evidence" with
  | Some s when List.length (Text.words evidence) < 5 ->
      add s.line "Evidence names nothing the claims rest on."
        "List the data files, the methods and the key sources the paper's claims rest on."
  | _ -> ());
  let look_section = C.find doc "Look" in
  let look, look_problems = Lfm_office.Theme.parse_look look_section in
  List.iter (fun (p : Lfm_office.Theme.problem) -> add p.line p.message p.hint) look_problems;
  ( {
      name = String.trim doc.title;
      thesis;
      kind;
      outline;
      evidence;
      look;
      look_line = (match look_section with Some s -> s.line | None -> 1);
    },
    List.stable_sort (fun (a, _, _) (b, _, _) -> compare a b) (List.rev !out) )

let words t = List.fold_left (fun a s -> a + s.words) 0 t.outline

let%fixture concept ?(kind = "empirical")
    ?(outline = "| Introduction | Why sleep matters for exams | 800 |") () =
  String.concat "\n"
    [
      "# Paper: Sleep and Exams";
      "## Thesis";
      "Students who sleep seven hours before an exam score higher than those who study through the \
       night.";
      "## Kind";
      kind;
      "## Outline";
      "| Section | Argument | Words |";
      "| --- | --- | --- |";
      outline;
      "## Evidence";
      "- data/scores.csv: 412 students, two semesters, sleep logged by wristband";
      "## Look";
      "Text font: Lora";
      "Accent: #22577A";
    ]

let%test "a plain concept reads with no problems" =
  let p, problems = read (concept ()) in
  problems = [] && p.name = "Sleep and Exams" && p.kind = Some Empirical
  && List.map (fun s -> (s.title, s.words, s.line)) p.outline = [ ("Introduction", 800, 9) ]
  && words p = 800
  && p.look_line = 12

let%test "an unknown kind, rows without arguments or words are found at their lines" =
  let _, problems =
    read
      (concept ~kind:"essay"
         ~outline:"| Methods | Do | many |\n| Results | What the scores show | 1,200 |" ())
  in
  List.map (fun (l, m, _) -> (l, m)) problems
  = [
      (4, "Kind \"essay\" is none lfm knows.");
      (9, "Section \"Methods\" has no argument.");
      (9, "Section \"Methods\" has no word count.");
    ]
