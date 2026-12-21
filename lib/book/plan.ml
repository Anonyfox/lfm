open Lfm_base
module C = Lfm_concept.Concept

type kind = Fiction | Nonfiction
type status = Planned | Draft | Done

type row = {
  n : int;
  title : string;
  change : string;
  resists : string;
  on_stage : string list;
  words : int;
  file : string;
  status : status;
  line : int;
}

type beat = { beat : string; chapter : int; what : string }
type matter = { part : string; front : bool; mfile : string; mline : int }

type t = {
  kind : kind;
  language : string option;
  author : string;
  trim : string;
  narrator : string option;
  matter : matter list;
  title : string;
  subtitle : string;
  notice : string;
  cast : (string * string) list;
  canon : (string * string * string) list;
  arc : beat list;
  sample : string option;
  chapters : row list;
  sections : (string * string) list;
  words : int;
}

let file = "concept.md"
let beats = [ "Opening"; "Turn"; "Worst"; "Climax"; "Ending" ]
let min_words = 300
let max_words = 20000
let tolerance = 0.25
let max_share = 0.10
let max_row_words = 60
let max_notice_words = 50

let specs =
  List.map
    (fun (name, optional) -> { C.name; optional })
    [
      ("Book", false);
      ("Reader", false);
      ("Promise", false);
      ("Change", false);
      ("Spark", false);
      ("Cast", false);
      ("Canon", false);
      ("Arc", false);
      ("Voice", false);
      ("Chapters", false);
      ("Matter", true);
      ("Imagery", true);
      ("Look", true);
      ("Changelog", true);
    ]

let chapter_cols = [ "#"; "Title"; "Change"; "Resists"; "On stage"; "Words"; "File"; "Status" ]

(* "[01](chapters/01.md)" or a bare path. *)
let link cell =
  let cell = String.trim cell in
  match (String.index_opt cell '(', String.rindex_opt cell ')') with
  | Some a, Some b when b > a -> String.sub cell (a + 1) (b - a - 1)
  | _ -> cell

let unquote s =
  let s = String.trim s in
  let n = String.length s in
  if n >= 2 && s.[0] = '"' && s.[n - 1] = '"' then String.sub s 1 (n - 2) else s

let words_of s = Lfm_lang.Split.word_count s

(* A quoted line of four words or more: dialogue the plan dictates. *)
let quoted_line s =
  let n = String.length s in
  (* The next quote mark at or after byte [i]: where it starts and ends. *)
  let rec mark i =
    if i >= n then None
    else
      let c = Utf8.code s i and l = Utf8.size s i in
      if Utf8.quote_mark c then Some (i, i + l) else mark (i + l)
  in
  let rec quotes i =
    match mark i with
    | None -> false
    | Some (_, a) -> (
        match mark a with
        | None -> false
        | Some (b, e) -> words_of (String.sub s a (b - a)) >= 4 || quotes e)
  in
  quotes 0

let%test "a quoted line is four words or more between a quote mark and the next" =
  quoted_line "She said \"we go to the sea now\" and left."
  && quoted_line "Er rief: \xe2\x80\x9eWir gehen jetzt ans Meer.\xe2\x80\x9c"
  && (not (quoted_line "\"Hi,\" she said to him today, \"bye.\""))
  && not (quoted_line "No quotes in this line at all.")

let parse ?known ~file:path text =
  let found = ref [] in
  let add ?(rule = Book_rules.concept) line message fix =
    found := Rule.at rule path ~line message ~fix :: !found
  in
  let doc, problems, last =
    C.parse_format ~heading:"# Book: " ~what:"<working name>" ~specs ~file:path text
  in
  List.iter (fun (p : Lfm_research.Md.problem) -> add p.line p.message p.hint) problems;
  List.iter
    (fun (s : C.spec) ->
      if (not s.optional) && C.find doc s.name = None then
        add last
          ("Missing section " ^ s.name ^ ".")
          "Write every section of the format; the chapters are written from it.")
    specs;
  let field sec name ~fix =
    match C.find doc sec with
    | None -> ""
    | Some s -> (
        match C.field s name with
        | Some (v, _) when String.trim v <> "" -> unquote v
        | _ ->
            add s.line (Printf.sprintf "%s has no %s: line." sec name) fix;
            "")
  in
  let kind =
    match
      String.lowercase_ascii (field "Book" "Kind" ~fix:"Write Kind: fiction or Kind: nonfiction.")
    with
    | "nonfiction" -> Nonfiction
    | "fiction" -> Fiction
    | "" -> Fiction
    | other ->
        add
          (Option.fold ~none:last ~some:(fun (s : C.section) -> s.line) (C.find doc "Book"))
          (Printf.sprintf "Kind %s is neither fiction nor nonfiction." (Text.quote other))
          "Write Kind: fiction or Kind: nonfiction.";
        Fiction
  in
  let title = field "Book" "Title" ~fix:"Write Title: \"<the title>\"." in
  let language =
    match C.find doc "Book" with
    | Some s -> (
        match C.field s "Language" with
        | Some (v, _) when String.trim v <> "" -> Some (Lfm_base.Lang_tag.primary (String.trim v))
        | _ -> None)
    | None -> None
  in
  let author =
    match C.find doc "Book" with
    | Some s -> (
        (* "Open: …" is the owner's question, never a name to print. *)
        match C.field s "Author" with
        | Some (v, _) when not (Text.starts_with_ci ~prefix:"Open:" (String.trim v)) -> unquote v
        | _ -> "")
    | None -> ""
  in
  let trim =
    match C.find doc "Look" with
    | Some sec -> (
        match C.field sec "Trim" with
        | Some (v, n) ->
            let v = String.trim v in
            if List.mem_assoc v Pages.trims then v
            else (
              add n
                (Printf.sprintf "Trim %s is not one lfm prints." (Text.quote v))
                ("Use one of " ^ String.concat ", " (List.map fst Pages.trims) ^ ".");
              Pages.default_trim)
        | None -> Pages.default_trim)
    | None -> Pages.default_trim
  in
  let notice =
    match C.find doc "Book" with
    | Some s -> (
        match C.field s "Notice" with
        | Some (v, n) ->
            let v = unquote v in
            let w = Lfm_lang.Split.word_count v in
            if w > max_notice_words then
              add n
                (Printf.sprintf "Notice has %d words; the copyright page takes %d." w
                   max_notice_words)
                "Say only what the subject requires, in a sentence or two.";
            v
        | None -> "")
    | None -> ""
  in
  let subtitle =
    match C.find doc "Book" with
    | Some s -> ( match C.field s "Subtitle" with Some (v, _) -> unquote v | None -> "")
    | None -> ""
  in
  ignore (field "Reader" "Not for" ~fix:"Write Not for: who should not pick it up.");
  ignore (field "Promise" "Won't cover" ~fix:"Write Won't cover: what the book leaves out.");
  ignore
    (field "Change" "Whose"
       ~fix:"Write Whose: the reader, or the person in Cast whose situation changes.");
  ignore (field "Change" "Before" ~fix:"Write Before: their situation at the start, observable.");
  ignore (field "Change" "After" ~fix:"Write After: their situation at the end, observable.");
  ignore (field "Voice" "Person" ~fix:"Write Person: first, second, or third (close or wide).");
  ignore (field "Voice" "Tense" ~fix:"Write Tense: past or present.");
  (* Spark: its idea, and at least two obvious versions struck. *)
  (match C.find doc "Spark" with
  | None -> ()
  | Some s ->
      let struck =
        List.filter
          (fun (l : C.line) ->
            Text.starts_with_ci ~prefix:"Obvious:" (String.trim l.text)
            && Text.contains l.text "struck:")
          (C.items s)
      in
      if List.length struck < 2 then
        add s.line "Spark strikes fewer than two obvious versions."
          "Add - Obvious: <the version any writer would produce> - struck: <why not>, at least \
           twice.");
  let cast =
    match C.find doc "Cast" with
    | None -> []
    | Some s ->
        let l =
          List.filter_map
            (fun (l : C.line) ->
              match String.index_opt l.text ':' with
              | Some i when i > 0 ->
                  Some
                    ( String.trim (String.sub l.text 0 i),
                      String.trim (String.sub l.text (i + 1) (String.length l.text - i - 1)) )
              | _ -> None)
            (C.items s)
        in
        if l = [] then
          add s.line "Cast names nobody."
            "Write - <Name>: <role>; wants …; stands in the way: …; speaks …";
        l
  in
  let canon =
    match C.find doc "Canon" with
    | None -> []
    | Some s ->
        let rows, ok = C.table s [ "Fact"; "Value"; "Source" ] in
        if not ok then
          add s.line "Canon's table is not | Fact | Value | Source |."
            "Write the table with exactly these columns.";
        List.filter_map
          (fun (r : C.row) ->
            match r.cells with
            | [ f; v; src ] ->
                let src = String.trim src in
                if kind = Nonfiction then begin
                  let cited = C.citations src <> [] || Text.contains src "http" in
                  (* A guide's composite case is invented on purpose; a fact about the world is not. *)
                  if
                    (not cited)
                    && (not (Text.starts_with_ci ~prefix:"Open:" src))
                    && not (Text.equal_ci src "invented")
                  then
                    add ~rule:Book_rules.evidence r.rn
                      (Printf.sprintf "Canon fact %s has no source." (Text.quote (String.trim f)))
                      "Cite a research ID or link the source, write invented for a composite case, \
                       or Open: for the owner."
                end;
                Some (String.trim f, String.trim v, src)
            | _ -> None)
          rows
  in
  let chapters =
    match C.find doc "Chapters" with
    | None -> []
    | Some s ->
        let rows, ok = C.table s chapter_cols in
        if not ok then
          add s.line
            "Chapters' table is not | # | Title | Change | Resists | On stage | Words | File | \
             Status |."
            "Write the table with exactly these columns.";
        List.filter_map
          (fun (r : C.row) ->
            match r.cells with
            | [ n; title; change; resists; stage; words; f; status ] ->
                let n = Option.value (int_of_string_opt (String.trim n)) ~default:0 in
                let words = Option.value (int_of_string_opt (String.trim words)) ~default:0 in
                let status =
                  match String.lowercase_ascii (String.trim status) with
                  | "draft" -> Draft
                  | "done" -> Done
                  | "planned" | "" -> Planned
                  | other ->
                      add r.rn
                        (Printf.sprintf "Chapter %d's status %s is not planned, draft or done." n
                           (Text.quote other))
                        "Write planned, draft or done.";
                      Planned
                in
                let need what v =
                  if String.trim v = "" then
                    add r.rn
                      (Printf.sprintf "Chapter %d has no %s." n what)
                      "Fill it: the chapter is written from this row."
                in
                need "title" title;
                need "Change (what is different at its end)" change;
                need "Resists (what pushes back)" resists;
                need "On stage (who or what it is about)" stage;
                if words < min_words || words > max_words then
                  add r.rn
                    (Printf.sprintf "Chapter %d's target of %d words is outside %d to %d." n words
                       min_words max_words)
                    "Set a target a chapter can hold.";
                let row_words = words_of change + words_of resists + words_of stage in
                if row_words > max_row_words then
                  add ~rule:Book_rules.plan r.rn
                    (Printf.sprintf
                       "Chapter %d's row has %d words; a row of more than %d writes the chapter." n
                       row_words max_row_words)
                    "Say what changes and what resists; leave the scenes to the chapter.";
                if quoted_line change || quoted_line resists then
                  add ~rule:Book_rules.plan r.rn
                    (Printf.sprintf "Chapter %d's row quotes a line." n)
                    "Describe what is said and what it costs; the chapter finds the words.";
                Some
                  {
                    n;
                    title = String.trim title;
                    change = String.trim change;
                    resists = String.trim resists;
                    on_stage =
                      List.filter (( <> ) "")
                        (List.map String.trim (String.split_on_char ',' stage));
                    words;
                    file = link f;
                    status;
                    line = r.rn;
                  }
            | _ -> None)
          rows
  in
  List.iteri
    (fun i (r : row) ->
      if r.n <> i + 1 then
        add r.line
          (Printf.sprintf "Chapter row %d is numbered %d." (i + 1) r.n)
          "Number the chapters 1, 2, 3 in order.")
    chapters;
  let arc =
    match C.find doc "Arc" with
    | None -> []
    | Some s ->
        let rows, ok = C.table s [ "Beat"; "Chapter"; "What happens" ] in
        if not ok then
          add s.line "Arc's table is not | Beat | Chapter | What happens |."
            "Write the table with exactly these columns.";
        let got =
          List.filter_map
            (fun (r : C.row) ->
              match r.cells with
              | [ b; c; w ] -> (
                  match int_of_string_opt (String.trim c) with
                  | Some c when c >= 1 && c <= List.length chapters ->
                      Some ({ beat = String.trim b; chapter = c; what = String.trim w }, r.rn)
                  | _ ->
                      add r.rn
                        (Printf.sprintf "Beat %s names no chapter of the plan." (String.trim b))
                        "Name the chapter it happens in.";
                      None)
              | _ -> None)
            rows
        in
        List.iter
          (fun b ->
            if not (List.exists (fun ((x : beat), _) -> Text.equal_ci x.beat b) got) then
              add s.line
                (Printf.sprintf "Arc has no %s." b)
                "Name the beat and its chapter: Opening, Turn, Worst (the hardest setback or \
                 objection), Climax, Ending.")
          beats;
        let chapter_of b =
          List.find_map
            (fun ((x : beat), _) -> if Text.equal_ci x.beat b then Some x.chapter else None)
            got
        in
        let rec order = function
          | a :: (b :: _ as rest) ->
              (match (chapter_of a, chapter_of b) with
              | Some x, Some y when x > y ->
                  add s.line
                    (Printf.sprintf "Arc's %s (chapter %d) comes after its %s (chapter %d)." a x b y)
                    "Order the beats: Opening, Turn, Worst, Climax, Ending."
              | _ -> ());
              order rest
          | _ -> ()
        in
        order beats;
        List.map fst got
  in
  (* A first-person book's narrator is "I", never named on the page: Change's Whose when Person is
     first. *)
  let narrator =
    let get sec k = Option.bind (C.find doc sec) (fun s -> Option.map fst (C.field s k)) in
    match (get "Voice" "Person", get "Change" "Whose") with
    | Some p, Some w when Text.starts_with_ci ~prefix:"first" (String.trim p) ->
        Some (String.trim w)
    | _ -> None
  in
  let matter =
    match C.find doc "Matter" with
    | None -> []
    | Some sec ->
        let rows, ok = C.table sec [ "Part"; "Place"; "File" ] in
        if not ok then
          add sec.line "Matter's table is not | Part | Place | File |."
            "Write the table with exactly these columns.";
        List.filter_map
          (fun (r : C.row) ->
            match r.cells with
            | [ part; place; f ] ->
                let place = String.lowercase_ascii (String.trim place) in
                if place <> "front" && place <> "back" then (
                  add r.rn
                    (Printf.sprintf "Matter %s is placed %s, not front or back." (String.trim part)
                       (Text.quote place))
                    "Write front (before chapter one) or back (after the last chapter).";
                  None)
                else
                  Some
                    {
                      part = String.trim part;
                      front = place = "front";
                      mfile = link f;
                      mline = r.rn;
                    }
            | _ -> None)
          rows
  in
  let sample =
    match C.find doc "Voice" with
    | Some s -> Option.map (fun (v, _) -> link v) (C.field s "Sample")
    | None -> None
  in
  if sample = None then
    add
      (Option.fold ~none:last ~some:(fun (s : C.section) -> s.line) (C.find doc "Voice"))
      "Voice has no Sample: line."
      "Write three versions of page one, keep the one that fits the Spark as voice.md, and link \
       it: Sample: [voice](voice.md).";
  (* Citations exist. *)
  (match known with
  | None -> ()
  | Some known ->
      Array.iteri
        (fun i line ->
          List.iter
            (fun id ->
              if not (known id) then
                add ~rule:Book_rules.evidence (i + 1)
                  (Printf.sprintf "%s is cited but not in the research."
                     (Lfm_research.Research.Id.to_string id))
                  "Cite an ID the research has, or add the voice or peer to the research.")
            (C.citations line))
        (Lfm_research.Md.lines text));
  let words = words_of text in
  let target = List.fold_left (fun a (r : row) -> a + r.words) 0 chapters in
  if target > 0 && float_of_int words > max_share *. float_of_int target then
    add ~rule:Book_rules.plan 1
      (Printf.sprintf
         "The concept has %d words, %.0f%% of the book's %d; a plan this long writes the book."
         words
         (100. *. float_of_int words /. float_of_int target)
         target)
      "Cut the plan to what changes, what resists and the facts; the chapters hold the rest.";
  let sections = List.map (fun (s : C.section) -> (s.name, C.text s)) doc.order in
  ( {
      kind;
      language;
      author;
      trim;
      narrator;
      matter;
      title;
      subtitle;
      notice;
      cast;
      canon;
      arc;
      sample;
      chapters;
      sections;
      words;
    },
    List.rev !found @ Lfm_concept.Concept_sections.open_findings doc )

let names t =
  List.map fst t.cast @ List.filter_map (fun (f, _, _) -> if f = "" then None else Some f) t.canon

(* ── Tests ── *)

let%fixture concept ?(kind = "fiction") ?(rows = "") ?(arc = "") ?(canon = "") () =
  let rows =
    if rows <> "" then rows
    else
      "| 1 | Die Klemme | Marie verliert ihren Abendauftritt | Der Router fällt aus | Marie, \
       Sabine | 3000 | [01](chapters/01.md) | draft |\n\
       | 2 | Die Liste | Marie sagt Henrik ab | Henrik braucht sie | Marie, Henrik | 3000 | \
       [02](chapters/02.md) | planned |\n\
       | 3 | Der Abend | Marie wählt Thomas | Ihre Angst vor dem Alleinsein | Marie, Thomas | 3000 \
       | [03](chapters/03.md) | planned |"
  in
  let arc =
    if arc <> "" then arc
    else
      "| Opening | 1 | Marie verliert den Auftritt |\n\
       | Turn | 2 | Sie sagt ab |\n\
       | Worst | 2 | Henrik geht |\n\
       | Climax | 3 | Sie wählt |\n\
       | Ending | 3 | Ein Tisch für zwei |"
  in
  let canon = if canon <> "" then canon else "| Marie | 47, Sachbearbeiterin | invented |" in
  String.concat "\n"
    [
      "# Book: Die nächste Schicht";
      "## Book";
      "Kind: " ^ kind;
      "Title: \"Die nächste Schicht\"";
      "## Reader";
      "Frauen um die fünfzig, die Liebesromane lesen.";
      "Not for: Leser harter Fantasy.";
      "## Promise";
      "Ein Jahr, in dem eine Frau sich wählt.";
      "Won't cover: Magie als System.";
      "## Change";
      "Whose: Marie";
      "Before: Sie arbeitet für alle.";
      "After: Sie deckt für zwei.";
      "## Spark";
      "Die Karten zeigen ihr nur ihre eigene Zukunft.";
      "- Obvious: Eine Hexe in der Großstadt - struck: tausendmal gelesen";
      "- Obvious: Schicksalsgefährten - struck: keine Wahl, keine Spannung";
      "## Cast";
      "- Marie: Sachbearbeiterin; wants gesehen werden";
      "- Henrik: Chef; wants Kontrolle";
      "## Canon";
      "| Fact | Value | Source |";
      "| --- | --- | --- |";
      canon;
      "## Arc";
      "| Beat | Chapter | What happens |";
      "| --- | --- | --- |";
      arc;
      "## Voice";
      "Person: third, close";
      "Tense: past";
      "Sample: [voice](voice.md)";
      "## Chapters";
      "| # | Title | Change | Resists | On stage | Words | File | Status |";
      "| --- | --- | --- | --- | --- | --- | --- | --- |";
      rows;
      "";
    ]

let%fixture rules ds = List.map (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule) ds

let%test "a complete concept parses into its plan with no findings" =
  let p, ds = parse ~file:"concept.md" (concept ()) in
  ds = [] && p.kind = Fiction && p.title = "Die nächste Schicht"
  && List.length p.chapters = 3
  && List.length p.arc = 5
  && (List.hd p.chapters).on_stage = [ "Marie"; "Sabine" ]
  && (List.hd p.chapters).status = Draft
  && (List.hd p.chapters).file = "chapters/01.md"
  && p.sample = Some "voice.md"
  && List.mem "Henrik" (names p)

let%test "missing and misordered beats, an empty Resists, a dictated line and a runaway row" =
  let arc = "| Opening | 1 | x |\n| Turn | 3 | y |\n| Worst | 2 | z |\n| Climax | 3 | w |" in
  let long = String.concat " " (List.init 70 (fun _ -> "wort")) in
  let rows =
    "| 1 | A | Marie sagt: \"Ich gehe jetzt nach Hause, Henrik.\" | x | Marie | 3000 | \
     [01](chapters/01.md) | planned |\n\
     | 2 | B | " ^ long
    ^ " |  | Marie | 3000 | [02](chapters/02.md) | planned |\n\
       | 3 | C | c | r | Marie | 3000 | [03](chapters/03.md) | planned |"
  in
  let _, ds = parse ~file:"concept.md" (concept ~arc ~rows ()) in
  let msgs = List.map (fun (d : Diagnostic.t) -> d.message) ds in
  let has s = List.exists (fun m -> Text.contains m s) msgs in
  has "Arc has no Ending"
  && has "Turn (chapter 3) comes after its Worst"
  && has "Chapter 2 has no Resists"
  && has "Chapter 1's row quotes a line"
  && has "Chapter 2's row has 71 words"
  && List.mem "book.plan" (rules ds)

let%test "nonfiction needs a source or invented for every canon fact; fiction may leave it empty" =
  let canon =
    "| Zinssatz | 3,1 % |  |\n| Quote | 42 % | V003 |\n| Fall Jo | Mieterin, 28 | invented |"
  in
  let _, fic = parse ~file:"concept.md" (concept ~canon ()) in
  let _, non = parse ~file:"concept.md" (concept ~kind:"nonfiction" ~canon ()) in
  (not (List.mem "book.evidence" (rules fic)))
  && List.length (List.filter (( = ) "book.evidence") (rules non)) = 1

let%test "a cited ID the research lacks is reported when the research is known" =
  let canon = "| Quote | 42 % | V003 |" in
  let _, ds = parse ~known:(fun _ -> false) ~file:"concept.md" (concept ~canon ()) in
  List.mem "book.evidence" (rules ds)

let%test "a plan longer than a tenth of the book is warned" =
  let rows =
    "| 1 | A | c | r | Marie | 300 | [01](chapters/01.md) | planned |\n\
     | 2 | B | c | r | Marie | 300 | [02](chapters/02.md) | planned |\n\
     | 3 | C | c | r | Marie | 300 | [03](chapters/03.md) | planned |"
  in
  let _, ds = parse ~file:"concept.md" (concept ~rows ()) in
  List.exists
    (fun (d : Diagnostic.t) -> Text.contains d.message "a plan this long writes the book")
    ds

(* Every finding at a line of the text, or the one after its last (a section missing at the end). *)
let%fixture lines_within text (ds : Diagnostic.t list) =
  let n = List.length (String.split_on_char '\n' text) in
  List.for_all
    (fun (d : Diagnostic.t) ->
      match d.location with Some { at = Some p; _ } -> p.line >= 1 && p.line <= n + 1 | _ -> true)
    ds

let%prop
    "never raises on concept-like input; findings and rows sit at lines of the text [budget 400ms: \
     300 generated concepts]" =
  let lines = Array.of_list (String.split_on_char '\n' (concept ~kind:"nonfiction" ())) in
  let pieces =
    [
      "## Chapters";
      "## Arc";
      "## Cast";
      "## Canon";
      "## Matter";
      "## Look";
      "| 1 | x | y | z | Marie | 0 | [01](chapters/01.md) | done |";
      "| -3 | | | | | 99999999999999999999 | [](../x.md) | maybe |";
      "| Worst | 9 | z |";
      "| a | b |";
      "|";
      "Kind: fiction";
      "Kind:";
      "Trim: 6x9in";
      "Language: xx";
      "Notice: " ^ String.make 400 'a';
      "Open: who";
      "- Obvious: - struck:";
      "(V001)";
      "\xc3";
      "";
    ]
  in
  let gen =
    QCheck2.Gen.(
      map (String.concat "\n")
        (list_size (int_range 0 70)
           (oneof
              [
                map (fun i -> lines.(i)) (int_bound (Array.length lines - 1));
                oneof_list pieces;
                string_small;
              ])))
  in
  Fennec_hunt_prop.forall ~count:300 gen (fun text ->
      let n = List.length (String.split_on_char '\n' text) in
      let p, ds = parse ~known:(fun _ -> false) ~file:"concept.md" text in
      lines_within text ds && List.for_all (fun (r : row) -> r.line >= 1 && r.line <= n) p.chapters)

let%test "an Open: line in the plan stays in every report as concept.open, at its line" =
  let src = Text.replace_all (concept ()) ~sub:"## Reader\n" ~by:"## Reader\nOpen: which age?\n" in
  let _, ds = parse ~file:"concept.md" src in
  match List.filter (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "concept.open") ds with
  | [ d ] ->
      d.message = "Open question in Reader: which age?"
      &&
      let at = Option.get (Text.find src "Open:") in
      let line = List.length (String.split_on_char '\n' (String.sub src 0 at)) in
      d.location = Some (Diagnostic.file ~line "concept.md")
  | _ -> false
