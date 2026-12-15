type planned = Lfm_office.Plan.planned = {
  key : string;
  job : string;
  langs : string list;
  line : int;
}

type t = Lfm_office.Plan.t = {
  name : string;
  buyer : string;
  promise : string;
  planned : planned list;
  look : Lfm_office.Theme.look;
  look_line : int;
}

let file = Lfm_office.Plan.file

let kind =
  {
    Lfm_office.Plan.files = "Decks";
    file = "Deck";
    example = "briefing";
    translate = "translate it slide for slide";
    not_for = "Say who these decks are not for; it keeps them few and the listing honest.";
    job = "Say what the buyer does with this deck: present it, run it, teach it.";
    (* A slide sets its own spacing and takes no ornament. *)
    unused =
      [
        ("Paragraphs", "slides separate paragraphs by space, never by an indent.");
        ("Line height", "slides set PowerPoint's single line, so text fits its box in every app.");
        ("Ornament", "a slide break is the deck's only divider.");
      ];
  }

let read = Lfm_office.Plan.read kind

(* ── Tests ── *)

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
  && List.map (fun d -> d.key) p.planned = [ "briefing" ]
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
      (Lfm_base.Text.replace_all ~sub:"- Not for: companies with a safety officer.\n" ~by:""
         (concept ~decks:"" ())
      |> Lfm_base.Text.replace_all ~sub:"| Deck | Job |\n| --- | --- |\n" ~by:"Some decks.\n")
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
      |> Lfm_base.Text.replace_all ~sub:"| Deck | Job |\n| --- | --- |"
           ~by:"| Deck | Job | Languages |\n| --- | --- | --- |")
  in
  problems = []
  && List.map (fun d -> (d.key, d.langs)) p.planned = [ ("unterweisung", [ "de" ]); ("quiz", []) ]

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

let%fixture in_tree f = Lfm_base.Fs.fixture_tree "testdata/briefing" f

let%test "the briefing's concept reads clean" =
  match in_tree (fun () -> Lfm_base.Fs.read "testdata/briefing/concept.md") with
  | None -> false
  | Some text ->
      let p, problems = read text in
      problems = [] && List.map (fun d -> d.key) p.planned = [ "briefing" ]
