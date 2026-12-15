(* The concept checks (section 12): every section holds its decision in its shape, the citations exist
   in the research the page stands on and spread across it, open questions are listed, and the
   declared palette, type and imagery avoid the defaults of generated pages. They run on the merged
   concept (the page's sections over its site's); each finding names the file its section came from. *)
open Lfm_base
include Concept_rule
module C = Concept
module Md = Lfm_research.Md

let look ~page:(file, text) ?site () =
  let page, _, _ = C.parse ~file text in
  let doc =
    match site with
    | None -> page
    | Some (file, text) ->
        let site, _, _ = C.parse ~file text in
        C.merge ~site page
  in
  let colors, families =
    Concept_sections.style
      {
        add = (fun _ _ _ _ _ -> ());
        sourced = (fun ~file:_ ~line:_ _ -> false);
        intensity = Intensity.Balanced;
      }
      doc
  in
  (colors, families, Concept_deliverables.arts doc)

(* A page's concept.md, over its site's when there is one: the parse of both, the sections the merged
   concept misses, and the checks. Findings of the site's file repeat for every page; the caller
   reports each once. *)
let run ~research ~intensity ?source ?(deliverables = []) ?(page_optional = false)
    ~page:(page_file, page_text) ?site () =
  let at file =
    List.map (fun (p : Md.problem) -> Rule.at format file ~line:p.line p.message ~fix:p.hint)
  in
  let page, page_problems, last = C.parse ~file:page_file page_text in
  let doc, site_problems =
    match site with
    | Some (f, t) ->
        let s, ps, _ = C.parse ~file:f t in
        (C.merge ~site:s page, at f ps)
    | None -> (page, [])
  in
  (* A page whose products all sell in shops is optional; while its concept plans only them (no
     section of the page written), the page's sections are not missing and its evidence is the
     products'. *)
  let plans_page =
    List.exists
      (fun (s : C.section) ->
        List.exists (fun (sp : C.spec) -> sp.name = s.name && not sp.optional) C.sections)
      doc.order
  in
  let products_only = page_optional && not plans_page in
  let ds, summary =
    Concept_sections.check ~spread:(not products_only) ~page_file ~research ~intensity ?source doc
  in
  let summary = { summary with art = Concept_deliverables.arts doc } in
  ( at page_file page_problems @ site_problems
    @ (if products_only then [] else at page_file (C.missing doc ~last_line:last))
    @ ds
    @ Concept_deliverables.deliverable_findings ~kinds:deliverables ~page_file ~last doc,
    summary )

(* ── Tests (Go lfm's concept tests, carried over) ── *)

let%fixture today () = Option.get (Lfm_research.Day.of_ymd 2026 10 20)

(* 30 voices on 4 platforms and 6 peers. *)
let%fixture fixture_research () =
  let v = Buffer.create 4096 in
  Buffer.add_string v
    "# Human voices: X\n\n\
     ## Batch 2026-10-17 \xc2\xb7 from zero \xc2\xb7 queries: \"q\" \xc2\xb7 unreachable: none\n\n";
  let platforms = [| "Reddit"; "YouTube"; "Forum"; "App Store" |] in
  for i = 1 to 30 do
    Printf.bprintf v
      "### V%03d \xc2\xb7 %s \xc2\xb7 buyer \xc2\xb7 posted 2026-0%d-01 \xc2\xb7 fetched \
       2026-10-17 \xc2\xb7 via fetch\n\
       > voice %d\n\
       <https://example.com/v%d>\n\n"
      i
      platforms.(i mod 4)
      (1 + (i mod 9))
      i i
  done;
  let p = Buffer.create 4096 in
  Buffer.add_string p "# Competitor analysis: X\n\n## Batch 2026-10-17 \xc2\xb7 from zero\n\n";
  for i = 1 to 6 do
    Printf.bprintf p
      "### P%03d \xc2\xb7 Peer %d \xc2\xb7 https://example.com/p%d \xc2\xb7 fetched 2026-10-17 \
       \xc2\xb7 via browser\n"
      i i i;
    List.iter (fun f -> Printf.bprintf p "- %s: x\n" f) Lfm_research.Research.peer_fields
  done;
  fst
    (Lfm_research.Research_check.read ~today:(today ()) ~layer:Lfm_research.Research.Page
       ~dir:"research" ~voices:(Buffer.contents v) ~competitors:(Buffer.contents p) ())

let%fixture good =
  {|# Concept: X

## Voices

- They count the days until the next shift V001 V002
- Sleep is negotiated with the household V003 V004
- They photograph their blackout setups V005 V006
- Complaints about apps that assume nine to five V007 V008
- Rituals before the first night V009 V010
- Words they use: "zombie day" V011 V012
- Pride in surviving rotations V013 V014
- Dread of the switch back to days V015 V016

## Buyer

Nurses on rotating nights who already tried an app and quit it V007 V017.

## Decision path

1. Is this for my rota? → show their own week first
2. Will it work after nights? → a worked schedule from the research
3. What do I get? → the printable kit and its price

## Mechanism

Chosen: a rota planner that prints a schedule V018
Rejected: quiz: says little about their actual week
Rejected: explainer: no first value before scrolling

## Offer

Product: the printable rota kit
Price: 19 EUR, once
Delivery: PDF by email within minutes

## Facts

- Fact one V001
- Fact two V002
- Fact three V003
- Fact four P001
- Fact five P002
- Fact six https://example.org/study
- Fact seven V019
- Fact eight V020
- Fact nine V021
- Fact ten P003

## Axes

| Axis | Market | Voices | Chosen |
| --- | --- | --- | --- |
| Tone | clinical P001 P002 | joking V022 | joking |
| Light | bright P003 | dim rooms V023 | dim |
| Proof | ratings P004 | rota photos V024 | rota photos |
| Pace | still P005 | busy V025 | busy |
| Imagery | stock P006 | own photos V026 | own photos |

## Sparks

- The zombie day after the last night V011 V012
- Blackout setups shown off like trophies V005 V006 V026
- Counting down the rota on the fridge V001 V002

## Directions

1. App screenshot hero V001 → struck: the market baseline
2. Calm moon and stars V002 → struck: topic cliché
3. Fridge rota countdown V001 V002 → chosen
  Pushed: the rota flips day by day toward the zombie day V011
4. Trophy wall of blackout rooms V005 → struck: slows the first value
  Pushed: a wall the visitor adds their own room to
5. Zombie day survival log V011 → struck: too narrow
6. Household negotiation script V003 → struck: not the buyer's job
7. Shift clock dial V013 → struck: survives a peer swap
8. Night bus timetable V027 → struck: wrong arrival

## Concept

The page is the fridge rota, counting down to the zombie day V011 V001.

## Spine

1. Rota: the visitor enters their nights and sees their week
2. Plan: the worked schedule and why it works
3. Kit: what the printable contains and its price

## Palette

| Role | Color | Source |
| --- | --- | --- |
| ground | #1b1f2a | dim rooms V023 |
| text | #f3f4f6 | fridge paper V001 |
| accent | #e8a33d | sodium night light V028 |

## Type

| Role | Family | Source |
| --- | --- | --- |
| display | Recursive | rota handwriting V029 |
| text | system-ui | legibility on a phone at 4am |

## Form

Paper slips on a dark ground, square corners, no shadows.

## Imagery

| Image | Job | Art direction | Kind | Source |
| --- | --- | --- | --- | --- |
| fridge rota | protagonist | phone photo at night V005 | photo | the owner's phone V005 |

## Motion

- Moment: the countdown flips to zero
- Feedback: entered nights stamp onto the rota
- Reduced motion: the final state shows at once

## Copy

- Use: "zombie day", “rota” V011 V012
- Joke about the rota, never about patients V022
- Avoid wellness language V030

## Changelog

- 2026-10-18: first concept from the batch of 2026-10-17
|}

let%fixture check_text
    ?(research = { Lfm_research.Research_check.site = None; page = fixture_research () })
    ?(intensity = Intensity.Restrained) ?source text =
  run ~research ~intensity ?source ~page:("concept.md", text) ()

let%fixture has (ds, _) rule text =
  List.exists
    (fun (d : Diagnostic.t) ->
      (match rule with Some r -> d.rule = Rule.id r | None -> true)
      && Text.contains d.message text)
    ds

let%fixture replace s a b =
  match Text.find s a with
  | Some i ->
      String.sub s 0 i ^ b
      ^ String.sub s (i + String.length a) (String.length s - i - String.length a)
  | None -> failwith ("fixture lacks " ^ a)

let%test "the good concept is clean, and its summary counted" =
  let ds, s = check_text good in
  ds = []
  && s.chosen = "Fridge rota countdown V001 V002"
  && s.voices >= 20 && s.platforms = 4 && s.peers = 6
  && List.length s.colors = 3
  && List.length s.families = 2
  && s.imagery = 1
  && s.images = [ ("fridge rota", Image_kind.Photo) ]
  && s.use = [ "zombie day"; "rota" ]

let%test "every format defect is named" =
  List.for_all
    (fun (a, b, want) -> has (check_text (replace good a b)) None want)
    [
      ( "## Form\n\nPaper slips on a dark ground, square corners, no shadows.\n\n",
        "",
        "Missing section Form" );
      ("## Copy", "## Words", "Unknown section");
      ( "## Buyer\n\nNurses on rotating nights who already tried an app and quit it V007 V017.\n\n",
        "",
        "Missing section Buyer" );
      ("Night bus timetable V027 → struck: wrong arrival", "Night bus timetable V027", "no verdict");
      ( "Night bus timetable V027 → struck: wrong arrival",
        "Night bus timetable V027 → chosen",
        "marks 2 as chosen" );
      ( "1. App screenshot hero V001 → struck: the market baseline",
        "1. App screenshot hero V001 → chosen",
        "first two directions" );
      ( "- The zombie day after the last night V011 V012",
        "- The zombie day after the last night V011",
        "fewer than two voices" );
      ("| Light | bright P003 |", "| Light | bright |", "lacks peer IDs");
      ("#e8a33d", "orange", "#rrggbb");
      ("- Feedback: entered nights stamp onto the rota\n", "", "Motion lacks \"Feedback:\"");
      ( "1. Is this for my rota? → show their own week first",
        "1. Is this for my rota? show their own week first",
        "lacks \" → \"" );
      ("Paper slips on a dark ground", "<shape, corners …>", "placeholder");
      ("- Fact one V001", "- Fact one", "Fact without a source");
      ("- 2026-10-18: first concept", "- first concept", "does not start with a date");
      ("- 2026-10-18: first concept", "- 2026-13-45: first concept", "does not start with a date");
      ("Delivery: PDF by email within minutes\n", "", "Offer lacks \"Delivery:\"");
      ( "| text | system-ui |",
        "| text | system-ui, then Georgia at small sizes |",
        "is prose, not a font name" );
      ( "- Use: \"zombie day\", “rota” V011 V012",
        "- Use: zombie day V011",
        "Use names no quoted phrase" );
    ]

let%test "an Imagery row states its kind: none, an unknown word or the old four columns is format" =
  let row = "| phone photo at night V005 | photo |" in
  has
    (check_text (replace good row "| phone photo at night V005 | photograph |"))
    (Some format) "Imagery row \"fridge rota\" has the kind \"photograph\""
  && has
       (check_text (replace good row "| phone photo at night V005 | |"))
       (Some format) "has the kind none"
  && has
       (check_text
          (replace good
             "| Image | Job | Art direction | Kind | Source |\n\
              | --- | --- | --- | --- | --- |\n\
              | fridge rota | protagonist | phone photo at night V005 | photo | the owner's phone \
              V005 |"
             "| Image | Job | Art direction | Source |\n\
              | --- | --- | --- | --- |\n\
              | fridge rota | protagonist | phone photo at night V005 | generated |"))
       (Some format) "Imagery needs the table | Image | Job | Art direction | Kind | Source |"
  && (snd (check_text (replace good row "| phone photo at night V005 | Generated |"))).images
     = [ ("fridge rota", Image_kind.Generated) ]

let%test "open questions are listed, by section and by table row" =
  let ((_, s) as r) =
    check_text (replace good "Price: 19 EUR, once" "Price: Open: the owner sets it")
  in
  let ((_, rs) as row) =
    check_text (replace good "| the owner's phone V005 |" "| Open: the owner photographs it |")
  in
  has r (Some open_) "Open question in Offer: the owner sets it"
  && s.open_questions = 1
  && (not (has r (Some format) "Offer lacks"))
  && has row (Some open_) "Open question in Imagery row \"fridge rota\": the owner photographs it"
  && rs.imagery = 0

let%test "citations exist, and spread across the research" =
  has (check_text (replace good "V030" "V099")) (Some evidence) "V099 does not exist"
  && has
       (check_text
          ~research:
            {
              site = None;
              page =
                {
                  layer = Lfm_research.Research.Page;
                  dir = "research";
                  voices = None;
                  competitors = None;
                };
            }
          good)
       (Some evidence) "no research"
  && has
       (check_text (String.sub good 0 (Option.get (Text.find good "## Buyer"))))
       (Some evidence) "cites"

let%test "generator defaults in palette, type and imagery" =
  List.for_all
    (fun (a, b, want) -> has (check_text (replace good a b)) (Some defaults) want)
    [
      ("#e8a33d", "#6366f1", "stock generator accent");
      ( "| ground | #1b1f2a | dim rooms V023 |\n\
         | text | #f3f4f6 | fridge paper V001 |\n\
         | accent | #e8a33d |",
        "| ground | #555555 | dim rooms V023 |\n\
         | text | #777777 | fridge paper V001 |\n\
         | accent | #666666 |",
        "No two palette colors reach 4.5:1" );
      ("| display | Recursive |", "| display | Space Grotesk |", "display roster");
      ("| display | Recursive |", "| display | Inter |", "Every role uses a stock sans");
      ( "| Image | Job | Art direction | Kind | Source |\n\
         | --- | --- | --- | --- | --- |\n\
         | fridge rota | protagonist | phone photo at night V005 | photo | the owner's phone V005 |",
        "None: the page is a printed form V001",
        "plans no imagery" );
    ]

let%test "a warm off-white in the palette is an error" =
  List.for_all
    (fun hex ->
      List.exists
        (fun (d : Diagnostic.t) -> d.rule = Rule.id ground && d.severity = Severity.Error)
        (fst (check_text (replace good "#f3f4f6" hex))))
    [ "#f4f1ea"; "#faf7f2" ]

(* ── What the rewrite adds (sections 12 and 14) ── *)

let%test "the intensity level lives in config; a raised level needs a cited reason" =
  has
    (check_text (replace good "## Motion\n" "## Motion\nIntensity: immersive\n"))
    (Some format) "lives in config"
  && has
       (check_text ~intensity:Balanced good)
       (Some format) "Motion lacks \"Intensity reason:\" for a balanced page"
  && has
       (check_text (replace good "## Motion\n" "## Motion\nIntensity reason: it feels right\n"))
       (Some format) "cites neither"
  && not
       (has
          (check_text
             (replace good "## Motion\n"
                "## Motion\nIntensity reason: they film their setups V005\n"))
          (Some format) "Intensity")

let%test
    "a balanced or immersive Spine plans media, moment and interaction per section, with images" =
  let planned =
    replace good "1. Rota: the visitor enters their nights and sees their week"
      "1. Rota: the visitor enters their nights · media: the fridge photo · moment: the countdown \
       · interaction: the rota input"
  in
  let planned =
    replace planned "## Motion\n" "## Motion\nIntensity reason: they film their setups V005\n"
  in
  (* Rota plans all three; Plan and Kit plan none. *)
  let ds, _ = check_text ~intensity:Immersive planned in
  List.length
    (List.filter
       (fun (d : Diagnostic.t) ->
         Text.contains d.message "Spine section lacks media, moment, interaction")
       ds)
  = 2
  && (not (has (check_text planned) (Some format) "Spine section lacks"))
  && has
       (check_text ~intensity:Immersive
          (replace planned
             "| fridge rota | protagonist | phone photo at night V005 | photo | the owner's phone \
              V005 |\n"
             ""))
       (Some format) "plans media in 1 section, the Imagery table 0 images"

let%test
    "site and page IDs: SV and SP cite the site's research, and a site's concept cites only them" =
  let site_l, _ =
    Lfm_research.Research_check.read ~today:(today ()) ~layer:Lfm_research.Research.Site
      ~dir:"_research"
      ~voices:
        "# Human voices: S\n\n\
         ## Batch 2026-10-17 \xc2\xb7 from zero \xc2\xb7 queries: \"q\" \xc2\xb7 unreachable: none\n\n\
         ### SV001 \xc2\xb7 Reddit \xc2\xb7 buyer \xc2\xb7 posted unknown \xc2\xb7 fetched \
         2026-10-17 \xc2\xb7 via fetch\n\
         > site voice\n\
         <https://example.com/s>\n"
      ()
  in
  let research = { Lfm_research.Research_check.site = Some site_l; page = fixture_research () } in
  let site_text =
    "# Concept: Site\n\n\
     ## Copy\n\n\
     - Use: \"rota\" SV001\n\
     - Say nights, never shifts V002\n\
     - Short sentences SV001\n"
  in
  let page =
    replace good
      "## Copy\n\n\
       - Use: \"zombie day\", “rota” V011 V012\n\
       - Joke about the rota, never about patients V022\n\
       - Avoid wellness language V030\n\n"
      ""
  in
  let ds, s =
    run ~research ~intensity:Restrained ~page:("p/concept.md", page) ~site:("concept.md", site_text)
      ()
  in
  s.use = [ "rota" ]
  && List.exists
       (fun (d : Diagnostic.t) ->
         Text.contains d.message "The site's concept cites V002"
         && match d.location with Some l -> l.file = "concept.md" | None -> false)
       ds
  && not (List.exists (fun (d : Diagnostic.t) -> Text.contains d.message "Missing section Copy") ds)

let%test "links in facts and Source cells name files inside the site" =
  let source ~file:_ p = p = "theme.css" in
  let one target =
    has
      (check_text ~source (replace good "- Fact one V001" ("- Fact one [theme](" ^ target ^ ")")))
      None "Source"
  in
  (not (one "theme.css"))
  && (not (one "theme.css#colors"))
  && one "missing.css" && one "../secret" && one "/etc/passwd" && one "%2e%2e/secret"
  && has
       (check_text ~source
          (replace good "| ground | #1b1f2a | dim rooms V023 |"
             "| ground | #1b1f2a | [walls](../out.css) |"))
       None "outside the site"

let%prop "checking never raises and every finding points inside its file [budget 300ms: 300 texts]"
    =
 fun (text : string) ->
  let lines = List.length (String.split_on_char '\n' text) + 1 in
  List.for_all
    (fun (d : Diagnostic.t) ->
      match d.location with Some { at = Some p; _ } -> p.line >= 1 && p.line <= lines | _ -> true)
    (fst (check_text ("# Concept: X\n" ^ text)) @ fst (check_text text))

let%test
    "a product the page sells is planned: a Spark from a voice, a Device, its Art and where it \
     comes from, a cited Better, two obvious versions struck" =
  let with_plan plan =
    run
      ~research:{ Lfm_research.Research_check.site = None; page = fixture_research () }
      ~intensity:Intensity.Restrained ~deliverables:[ "printable" ]
      ~page:("concept.md", replace good "## Changelog" (plan ^ "\n## Changelog"))
      ()
  in
  let planned =
    "## Deliverables\n\n\
     ### Printable\n\n\
     Spark: the rota is the unit, one sheet per rotation V003\n\
     Device: a rotation strip along the top of every sheet\n\
     Art: drawn, one ink drawing of the walk-in per part opener, as SVG\n\
     Better: planners assume nine to five V007 P002\n\
     - a monthly calendar \xe2\x86\x92 struck: every planner has one\n\
     - a habit tracker \xe2\x86\x92 struck: nights break streaks V008\n"
  in
  fst (with_plan planned) = []
  && (snd (with_plan planned)).art = [ ("printable", Drawn) ]
  && has
       (with_plan
          "## Deliverables\n\n### Printable\n\nSpark: a weekly grid\nArt: some nice pictures\n")
       (Some deliverables) "Art names no source."
  && (snd
        (with_plan
           (Text.replace_all planned
              ~sub:"Art: drawn, one ink drawing of the walk-in per part opener, as SVG"
              ~by:"Art: none: a log sheet is read at a glance, pictures would crowd it")))
       .art
     = [ ("printable", No_art) ]
  && has
       (run
          ~research:{ Lfm_research.Research_check.site = None; page = fixture_research () }
          ~intensity:Intensity.Restrained ~deliverables:[ "printable" ] ~page:("concept.md", good)
          ())
       (Some deliverables) "The page sells a printable that concept.md does not plan."
  && has
       (with_plan
          "## Deliverables\n\n### Printable\n\nSpark: a weekly grid\nBetter: nicer\n- a calendar\n")
       (Some deliverables) "The Spark cites no voice."
  && has
       (with_plan
          "## Deliverables\n\n### Printable\n\nSpark: a weekly grid\nBetter: nicer\n- a calendar\n")
       (Some deliverables) "Better cites no research."
  && has
       (with_plan
          "## Deliverables\n\n### Printable\n\nSpark: a weekly grid\nBetter: nicer\n- a calendar\n")
       (Some deliverables) "Printable strikes 0 obvious versions; strike at least 2."
  && has
       (with_plan
          "## Deliverables\n\n### Printable\n\nSpark: a weekly grid\nBetter: nicer\n- a calendar\n")
       (Some deliverables) "Printable has no Device."
  && has
       (with_plan "## Deliverables\n\n### Book\n\nSpark: x V001\n")
       (Some deliverables) "Deliverables plans no Printable."

(* The Codex trial (2026-12-13): a spreadsheet sold only in shops, its plan alone in concept.md,
   and 17 warnings for page sections it was never going to write. *)
let%test "a concept planning only products sold in shops is not missing the page's sections" =
  let plan =
    "# Concept: X\n\n\
     ## Deliverables\n\n\
     ### Spreadsheet\n\n\
     Spark: the rota is the unit, one sheet per rotation V003\n\
     Device: a rotation strip along the top of every sheet\n\
     Art: none: a log is read at a glance\n\
     Better: planners assume nine to five V007 P002\n\
     - a monthly calendar \xe2\x86\x92 struck: every planner has one\n\
     - a habit tracker \xe2\x86\x92 struck: nights break streaks V008\n\
     Open: the price\n"
  in
  let go ?page_optional text =
    run
      ~research:{ Lfm_research.Research_check.site = None; page = fixture_research () }
      ~intensity:Intensity.Restrained ~deliverables:[ "spreadsheet" ] ?page_optional
      ~page:("concept.md", text) ()
  in
  let optional = go ~page_optional:true plan in
  has (go plan) None "Missing section Voices."
  && has (go plan) (Some evidence) "cite at least"
  && (not (has optional None "Missing section"))
  && (not (has optional (Some evidence) "cite at least"))
  && has optional (Some open_) "Open question in Deliverables: the price"
  (* Once a section of the page is written, the page is planned and held whole. *)
  && has
       (go ~page_optional:true
          (Text.replace_all plan ~sub:"## Deliverables"
             ~by:"## Copy\n\nSales page deferred.\n\n## Deliverables"))
       None "Missing section Voices."
