(* The concept checks (section 12): every section holds its decision in its shape, the citations exist
   in the research the page stands on and spread across it, open questions are listed, and the
   declared palette, type and imagery avoid the defaults of generated pages. They run on the merged
   concept (the page's sections over its site's); each finding names the file its section came from. *)
open Lfm_base
module C = Concept
module Md = Lfm_research.Md
module Day = Lfm_research.Day
module R = Lfm_research.Research
module RC = Lfm_research.Research_check
module Color = Lfm_palette.Color
module Stock = Lfm_palette.Stock

let min_voice_notes = 8
let min_path_steps = 3
let min_rejected = 2
let min_facts = 10
let min_axes = 5
let min_sparks = 3
let max_sparks = 5
let min_directions = 8
let min_spine = 3
let min_colors = 3
let min_copy = 3

let deliverables =
  Rule.define "concept.deliverables" ~severity:Severity.Error ~fixed:true
    ~help:
      "Errors when the page sells a deliverable (a folder in deliverables/) that concept.md does \
       not plan: its Deliverables section needs a ### block per deliverable with a Spark (the \
       product's organizing idea, from a detail of the buyer's world, citing a voice), a Device \
       (the visual mark from the Spark that recurs on every page), a Better line (what buyers miss \
       in the products they have, citing research) and at least two obvious versions struck with a \
       reason. A product planned from no research is the typical product; its look comes from the \
       concept's Palette and Type."
    "Every product the page sells is planned in concept.md from the research."

let format =
  Rule.define "concept.format" ~severity:Severity.Warning ~fixed:true
    ~help:
      "Warns when concept.md misses a section of the lfm-design format or a section does not hold \
       its decision in the expected shape: cited list items, the axes, palette, type and imagery \
       tables, numbered directions marked chosen or struck, the motion fields, and for balanced \
       and immersive pages the media, moment and interaction each Spine section brings. \
       Implementation reads this file as its only brief, so a missing or malformed section is a \
       decision nobody made. Fix the named line to match the format lfm skills design prints; \
       facts and Source cells cite research IDs, web sources or relative Markdown links to files \
       inside the site."
    "concept.md has every section of the lfm-design format, each holding a decision."

let evidence =
  Rule.define "concept.evidence" ~severity:Severity.Warning ~fixed:true
    ~help:
      "Warns when concept.md cites research IDs that do not exist, cites too little of the \
       research the page stands on (a third of the voices up to 20, three platforms, five peers), \
       or a site's concept cites one page's research. A concept that cites a handful of quotes \
       from one source is the builder's taste with footnotes. Cite the voices and peers that \
       support each decision, and collect more research first when the files are thin."
    "concept.md cites existing research, broadly enough to stand on it."

let open_ =
  Rule.define "concept.open" ~severity:Severity.Warning ~fixed:true
    ~help:
      "Warns for every \"Open: <question>\" in concept.md: facts only the owner can supply, such \
       as the price or the deliverable, and content that must be sourced before building. \
       Implementation must not invent these. Answer each with the owner or the sources, replace \
       the line with the decision, and compile again."
    "concept.md has no questions left open for the owner."

let defaults =
  Rule.define "concept.defaults" ~severity:Severity.Warning ~fixed:true
    ~help:
      "Warns when the declared palette uses the stock indigo or violet accents or holds no pair \
       readable as text, when a typeface comes from the generator display roster or one stock sans \
       does everything, and when the page plans no imagery. These defaults make a page read as \
       generated before anyone reads a word. Choose from the research instead; when the subject \
       truly calls for one, say why in the Source column and set this rule to off in rules."
    "concept.md avoids the palette, type and imagery defaults of generated pages."

let ground =
  Rule.define "concept.ground" ~severity:Severity.Error ~fixed:true
    ~help:
      "Errors when a declared palette colour is a warm off-white (OKLCH L at least 0.88, chroma \
       0.004 to 0.045, hue 45 to 115 degrees). Cream and beige grounds read as generated. Use \
       white, cool or neutral grey, dark, or a saturated colour from the subject."
    "The concept's palette has no warm off-white."

(* ── The summary the compile report and the page checks use ── *)

(** Where a deliverable's pictures come from, as its plan's [Art:] line says. *)
type art = Drawn | Owner | Licensed | Generated | No_art

type summary = {
  chosen : string;  (** The chosen direction. *)
  voices : int;  (** Distinct voice IDs cited. *)
  peers : int;
  platforms : int;  (** Distinct platforms among the cited voices. *)
  colors : Color.t list;  (** The declared palette. *)
  families : string list;  (** As written: a family or a stack. *)
  imagery : int;  (** Planned images, rows waiting on an Open: line left out. *)
  open_questions : int;
  use : string list;  (** Exact phrases the Copy section requires. *)
  avoid : string list;  (** And forbids. *)
  art : (string * art) list;
}

(* ── Small readers ── *)

(* Phrases in quotes at the start of a text, separated only by spaces, commas or semicolons: what
   follows is explanation. Any quote mark opens a phrase, and the next one closes it. *)
let quoted text =
  let n = String.length text in
  let mark i =
    if i >= n then None
    else
      let c, l = Utf8.decode text i in
      if Utf8.quote_mark c then Some l else None
  in
  let rec next_mark j =
    if j >= n then None else match mark j with Some l -> Some (j, l) | None -> next_mark (j + 1)
  in
  let rec go i acc =
    let rec skip j =
      if j < n && (text.[j] = ' ' || text.[j] = '\t' || text.[j] = ',' || text.[j] = ';') then
        skip (j + 1)
      else j
    in
    let i = skip i in
    match mark i with
    | None -> List.rev acc
    | Some l -> (
        match next_mark (i + l) with
        | Some (j, l') when j > i + l ->
            go (j + l') (String.trim (String.sub text (i + l) (j - i - l)) :: acc)
        | _ -> List.rev acc)
  in
  List.filter (( <> ) "") (go 0 [])

(* Words that never appear in a font family: the cell explains instead of naming a stack. *)
let prose_words =
  [ "then"; "or"; "and"; "at"; "with"; "for"; "in"; "as"; "on"; "plus"; "fallback"; "via"; "the" ]

let prose stack =
  List.find_opt
    (fun name ->
      let name = String.trim name in
      let unq = String.trim (String.map (fun c -> if c = '"' || c = '\'' then ' ' else c) name) in
      let words = List.filter (( <> ) "") (String.split_on_char ' ' unq) in
      List.length words > 5 || List.exists (fun w -> List.mem w prose_words) words)
    (String.split_on_char ',' stack)
  |> Option.map String.trim

(* "<shape, corners …>": a template placeholder left in. *)
let placeholder line =
  let n = String.length line in
  let rec scan i =
    match String.index_from_opt line i '<' with
    | None -> None
    | Some a -> (
        match String.index_from_opt line (a + 1) '>' with
        | None -> None
        | Some b ->
            let inner = String.sub line (a + 1) (b - a - 1) in
            if (not (String.contains inner '<')) && Text.contains inner "\xe2\x80\xa6" then
              Some (String.sub line a (b - a + 1))
            else if b + 1 < n then scan (a + 1)
            else None)
  in
  scan 0

let hex_value s =
  let n = String.length s in
  (n = 4 || n = 7)
  && s.[0] = '#'
  && String.for_all
       (fun c -> (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'))
       (String.sub s 1 (n - 1))

(* "2026-10-18: …": a real day, then the entry. *)
let dated s =
  String.length s >= 13
  && Day.parse (String.sub s 0 10) <> None
  && s.[10] = ':'
  && s.[11] = ' '
  && not (Text.is_space s.[12])

(* The targets of relative Markdown links: "[text](target)". *)
let local_links text =
  let n = String.length text in
  let rec go i acc =
    match String.index_from_opt text i '[' with
    | None -> List.rev acc
    | Some a -> (
        match String.index_from_opt text a ']' with
        | Some b
          when b + 1 < n
               && text.[b + 1] = '('
               && not (String.contains (String.sub text a (b - a)) '\n') -> (
            match String.index_from_opt text (b + 2) ')' with
            | Some e ->
                let target = String.sub text (b + 2) (e - b - 2) in
                if target <> "" && not (String.exists (fun c -> c = '(' || Text.is_space c) target)
                then go (e + 1) (target :: acc)
                else go (b + 1) acc
            | None -> List.rev acc)
        | _ -> go (a + 1) acc)
  in
  go 0 []

(* A link target as a local path: [None] for web links, [Some (Error ())] for paths that leave the
   folder, [Some (Ok path)] for a relative file. *)
let local_path target =
  let has_scheme =
    match String.index_opt target ':' with
    | Some i ->
        i > 0
        && String.for_all
             (fun c ->
               (c >= 'a' && c <= 'z')
               || (c >= 'A' && c <= 'Z')
               || (c >= '0' && c <= '9')
               || c = '+' || c = '-' || c = '.')
             (String.sub target 0 i)
    | None -> false
  in
  if has_scheme || String.starts_with ~prefix:"//" target then None
  else
    let cut c s = match String.index_opt s c with Some i -> String.sub s 0 i | None -> s in
    let path = Href.percent_decode (cut '?' (cut '#' target)) in
    if path = "" then None
    else
      let parts = String.split_on_char '/' path in
      if String.starts_with ~prefix:"/" path || List.mem ".." parts then Some (Error ())
      else Some (Ok path)

let plural = Human.plural

(* ── The checks ── *)

type source = file:string -> string -> bool
(** Whether a relative link in [file] names an existing file inside the site (symlinks resolved). *)

(* ── The checks, section by section ── *)

(* What every section check shares: where findings go, whether a source a line links exists, and the
   page's intensity. *)
type ctx = {
  add : Rule.t -> string -> int -> string -> string -> unit;
  sourced : file:string -> line:int -> string -> bool;
      (** A cited line: research IDs or a link; a relative link must name a file inside the site. *)
  intensity : Intensity.t;
}

let need cx (s : C.section) ok message hint =
  if not ok then cx.add format s.file s.line message hint

let rich cx = Intensity.compare cx.intensity Balanced >= 0

let voices_section cx (s : C.section) =
  let it = C.items s in
  need cx s
    (List.length it >= min_voice_notes)
    (Printf.sprintf "Voices codes %d observations; write at least %d." (List.length it)
       min_voice_notes)
    "Code the voices into phrases, feelings, rituals, self-made aesthetic and complaints, each \
     citing its voice IDs.";
  List.iter
    (fun (i : C.line) ->
      if C.ids i.text `Voice = [] then
        cx.add format s.file i.n "Observation without a voice ID."
          "Cite the voice IDs it comes from.")
    it

let buyer_section cx (s : C.section) =
  need cx s
    (C.ids (C.text s) `Voice <> [])
    "Buyer cites no voices."
    "Describe the buyer from the research and cite the voice IDs it rests on."

let path_section cx (s : C.section) =
  let it = C.items s in
  need cx s
    (List.length it >= min_path_steps && C.numbered s)
    (Printf.sprintf "Decision path has %d numbered steps; write at least %d." (List.length it)
       min_path_steps)
    "One numbered step per question the visitor asks, in order.";
  List.iter
    (fun (i : C.line) ->
      if not (Text.contains i.text " \xe2\x86\x92 ") then
        cx.add format s.file i.n
          "Step lacks \" \xe2\x86\x92 \" between the visitor's question and the section's job."
          "Write: <question> \xe2\x86\x92 <what the section does about it>.")
    it

let mechanism_section cx (s : C.section) =
  let chosen_m = Option.fold ~none:"" ~some:fst (C.field s "Chosen") in
  let rejected =
    List.length
      (List.filter
         (fun (l : C.line) ->
           String.starts_with ~prefix:"Rejected: "
             (Option.value (Text.drop_prefix ~prefix:"- " l.text) ~default:l.text))
         s.lines)
  in
  need cx s (chosen_m <> "") "Mechanism names no \"Chosen:\" mechanism."
    "Write \"Chosen: <mechanism and why>\".";
  need cx s (rejected >= min_rejected)
    (Printf.sprintf "Mechanism rejects %d alternatives; weigh at least %d." rejected min_rejected)
    "Add \"Rejected: <alternative>: <why>\" lines."

let offer_section cx (s : C.section) =
  List.iter
    (fun f ->
      let v = Option.fold ~none:"" ~some:fst (C.field s f) in
      need cx s (v <> "")
        ("Offer lacks \"" ^ f ^ ":\".")
        ("State what the buyer pays for, the price and how it arrives; write \"" ^ f
       ^ ": Open: <question>\" when only the owner can answer."))
    [ "Product"; "Price"; "Delivery" ]

let facts_section cx (s : C.section) =
  let it = C.items s in
  need cx s
    (List.length it >= min_facts)
    (Printf.sprintf "Facts lists %d; mine at least %d facts true of this subject." (List.length it)
       min_facts)
    "Numbers, timings, materials, vocabulary, rituals, failure modes; each with its source.";
  List.iter
    (fun (i : C.line) ->
      if not (cx.sourced ~file:s.file ~line:i.n i.text) then
        cx.add format s.file i.n "Fact without a source."
          "Cite a research ID, link the source page, or use a relative Markdown link to an \
           existing file in the site.")
    it

let axes_section cx (s : C.section) =
  let rows, header = C.table s [ "Axis"; "Market"; "Voices"; "Chosen" ] in
  need cx s header "Axes needs the table | Axis | Market | Voices | Chosen |."
    "One row per design axis the data separates.";
  need cx s
    (List.length rows >= min_axes)
    (Printf.sprintf "Axes has %d rows; find at least %d." (List.length rows) min_axes)
    "Use the axes where the market and the voices actually differ or agree.";
  List.iter
    (fun (r : C.row) ->
      match r.cells with
      | [ axis; market; vs; ch ] ->
          if C.ids market `Peer = [] || C.ids vs `Voice = [] || ch = "" then
            cx.add format s.file r.rn
              ("Axis " ^ Md.quote axis ^ " lacks peer IDs, voice IDs or a chosen position.")
              "The market cell cites peer IDs, the voices cell cites voice IDs, the chosen cell \
               decides."
      | _ ->
          cx.add format s.file r.rn "Axis row needs four cells."
            "| <axis> | <market position, peer IDs> | <voice position, voice IDs> | <chosen \
             position> |")
    rows

(* The sparks' voice IDs. *)
let sparks_section cx spark (s : C.section) =
  let it = C.items s in
  need cx s
    (List.length it >= min_sparks && List.length it <= max_sparks)
    (Printf.sprintf "Sparks lists %d; choose %d to %d." (List.length it) min_sparks max_sparks)
    "Sparks are specific, recurring voice details no peer uses.";
  List.iter
    (fun (i : C.line) ->
      let v = C.ids i.text `Voice in
      if List.length v < 2 then
        cx.add format s.file i.n "Spark rests on fewer than two voices."
          "A spark recurs in the voices; cite at least two voice IDs.";
      List.iter (fun id -> Hashtbl.replace spark id ()) v)
    it

(* The chosen direction, "" for none. *)
let directions_section cx (s : C.section) =
  let it = C.items s in
  need cx s
    (List.length it >= min_directions && C.numbered s)
    (Printf.sprintf "Directions lists %d numbered directions; write at least %d." (List.length it)
       min_directions)
    "Write directions fast, push each further, then strike.";
  let n_chosen = ref 0 and chosen = ref "" in
  List.iteri
    (fun k (i : C.line) ->
      let h = C.head s i.n in
      match Text.find h " \xe2\x86\x92 " with
      | None ->
          cx.add format s.file i.n "Direction has no verdict."
            "End it with \" \xe2\x86\x92 chosen\" or \" \xe2\x86\x92 struck: <reason>\"."
      | Some at ->
          let body = String.sub h 0 at
          and verdict = String.sub h (at + 5) (String.length h - at - 5) in
          (if String.trim verdict = "chosen" then (
             incr n_chosen;
             chosen := String.trim body;
             if k < 2 then
               cx.add format s.file i.n "One of the first two directions is chosen."
                 "The first two directions are the most probable ones; strike them and choose from \
                  the rest.")
           else
             match Text.drop_prefix ~prefix:"struck: " verdict with
             | Some r when String.trim r <> "" -> ()
             | _ ->
                 cx.add format s.file i.n
                   ("Verdict " ^ Md.quote verdict ^ " is neither chosen nor struck with a reason.")
                   "End with \" \xe2\x86\x92 chosen\" or \" \xe2\x86\x92 struck: <reason>\".");
          if C.ids body `Voice = [] then
            cx.add format s.file i.n "Direction cites no voice."
              "Build each direction on a spark and cite its voice IDs.")
    it;
  need cx s (!n_chosen = 1)
    (Printf.sprintf "Directions marks %d as chosen; choose exactly one." !n_chosen)
    "Implementation builds one concept.";
  !chosen

let concept_section cx spark (s : C.section) =
  need cx s
    (List.exists (Hashtbl.mem spark) (C.ids (C.text s) `Voice))
    "Concept cites none of the sparks."
    "Say how the chosen direction builds on its sparks, citing their voice IDs."

(* How many sections plan media (balanced and immersive pages plan what each brings, section 14). *)
let spine_section cx (s : C.section) =
  let planned_media = ref 0 in
  let it = C.items s in
  need cx s
    (List.length it >= min_spine && C.numbered s)
    (Printf.sprintf "Spine has %d numbered sections; write at least %d." (List.length it) min_spine)
    "One numbered line per page section, in order: <section>: <its job>.";
  List.iter
    (fun (i : C.line) ->
      (match Text.find i.text ": " with
      | Some at
        when String.trim (String.sub i.text 0 at) <> ""
             && String.trim (String.sub i.text (at + 2) (String.length i.text - at - 2)) <> "" ->
          ()
      | _ ->
          cx.add format s.file i.n "Spine line is not \"<section>: <job>\"."
            "Name the section and the job it does for the visitor.");
      if rich cx then (
        let fields =
          List.map String.trim
            (Text.replace_all i.text ~sub:" \xc2\xb7 " ~by:"\000" |> String.split_on_char '\000')
        in
        let value label =
          List.find_map (fun f -> Text.drop_prefix ~prefix:(label ^ ": ") f) fields
        in
        let lacking =
          List.filter
            (fun l -> match value l with Some v -> String.trim v = "" | None -> true)
            [ "media"; "moment"; "interaction" ]
        in
        if lacking <> [] then
          cx.add format s.file i.n
            (Printf.sprintf
               "Spine section lacks %s; at %s intensity each section plans what it brings."
               (String.concat ", " lacking)
               (Intensity.to_string cx.intensity))
            "Write: <section>: <job> \xc2\xb7 media: <what> \xc2\xb7 moment: <what moves> \xc2\xb7 \
             interaction: <what responds>; none where the level allows it.";
        match value "media" with
        | Some v when String.trim v <> "" && String.lowercase_ascii (String.trim v) <> "none" ->
            incr planned_media
        | _ -> ()))
    it;
  !planned_media

(* The declared colors. *)
let palette_section cx (s : C.section) =
  let rows, header = C.table s [ "Role"; "Color"; "Source" ] in
  need cx s header "Palette needs the table | Role | Color | Source |." "One row per color role.";
  need cx s
    (List.length rows >= min_colors)
    (Printf.sprintf "Palette has %d colors; declare at least %d roles." (List.length rows)
       min_colors)
    "Ground, text and accent at least; every color the page uses belongs here.";
  List.concat_map
    (fun (r : C.row) ->
      match r.cells with
      | [ role; hex; src ] when role <> "" && src <> "" && hex_value hex -> (
          ignore (cx.sourced ~file:s.file ~line:r.rn src);
          match Color.hex hex with Some c -> [ c ] | None -> [])
      | _ ->
          cx.add format s.file r.rn "Palette row needs a role, a #rrggbb color and its source."
            "| <role> | #rrggbb | <where it comes from> |";
          [])
    rows

(* The declared typefaces. *)
let type_section cx (s : C.section) =
  let rows, header = C.table s [ "Role"; "Family"; "Source" ] in
  need cx s header "Type needs the table | Role | Family | Source |." "One row per typeface role.";
  need cx s (rows <> []) "Type declares no typeface."
    "Name the family for each role, or a system stack.";
  List.concat_map
    (fun (r : C.row) ->
      match r.cells with
      | [ role; fam; src ] when role <> "" && fam <> "" && src <> "" -> (
          ignore (cx.sourced ~file:s.file ~line:r.rn src);
          match prose fam with
          | Some bad ->
              cx.add format s.file r.rn
                ("Family " ^ Md.quote bad ^ " is prose, not a font name.")
                "Write only the stack: <family>, <fallback families>, <generic family>; reasons go \
                 in the Source column.";
              []
          | None -> [ fam ])
      | _ ->
          cx.add format s.file r.rn "Type row needs a role, a family and its source."
            "| <role> | <family> | <why this face> |";
          [])
    rows

let form_section cx (s : C.section) =
  need cx s (s.lines <> []) "Form is empty."
    "Decide shape, corners, edges, elevation and the layout idea."

(* How many images are planned, rows waiting on the owner left out. *)
let imagery_section cx ~planned_media (s : C.section) =
  let rows, header = C.table s [ "Image"; "Job"; "Art direction"; "Source" ] in
  let none = Option.fold ~none:"" ~some:fst (C.field s "None") in
  need cx s
    (header || none <> "")
    "Imagery needs the table | Image | Job | Art direction | Source |."
    "Plan every image and its job; write \"None: <reason>\" only for a deliberately imageless page.";
  List.iter
    (fun (r : C.row) ->
      match r.cells with
      | [ a; b; c; d ] when a <> "" && b <> "" && c <> "" && d <> "" ->
          ignore (cx.sourced ~file:s.file ~line:r.rn d)
      | _ ->
          cx.add format s.file r.rn
            "Imagery row needs an image, its job, its art direction and how it is made."
            "| <image> | <job> | <art direction> | <generated, photographed, drawn, rendered> |")
    rows;
  if rich cx && List.length rows < planned_media then
    cx.add format s.file s.line
      (Printf.sprintf "The Spine plans media in %s, the Imagery table %s."
         (plural planned_media "section")
         (plural (List.length rows) "image"))
      "Give every section that brings media its row: what it shows, its job, its art direction, \
       how it is made.";
  List.length
    (List.filter (fun (r : C.row) -> not (Text.contains (String.concat " " r.cells) "Open: ")) rows)

(* The level lives in config (section 14); the concept keeps why. *)
let motion_section cx (s : C.section) =
  List.iter
    (fun (l : C.line) ->
      let t = String.trim (Option.value (Text.drop_prefix ~prefix:"- " l.text) ~default:l.text) in
      if t = "Intensity:" || String.starts_with ~prefix:"Intensity: " t then
        cx.add format s.file l.n "The intensity level lives in config, not in the concept."
          "Set \"intensity\" in lfm.json (or lfm-root.json for the site) and keep only \"Intensity \
           reason:\" here.")
    s.lines;
  (match C.field s "Intensity reason" with
  | Some (why, n) ->
      if C.citations why = [] && not (Text.contains why "http") then
        cx.add format s.file n "Intensity reason cites neither research nor a fact."
          "Cite the voice, peer or source that calls for this level."
  | None ->
      if cx.intensity <> Intensity.Restrained then
        cx.add format s.file s.line
          (Printf.sprintf "Motion lacks \"Intensity reason:\" for a %s page."
             (Intensity.to_string cx.intensity))
          "Say why the page needs this level, citing the research that calls for it.");
  List.iter
    (fun f ->
      let v = Option.fold ~none:"" ~some:fst (C.field s f) in
      need cx s (v <> "")
        ("Motion lacks \"" ^ f ^ ":\".")
        "Decide the motion moments, the feedback motion and what each shows with reduced motion.")
    [ "Moment"; "Feedback"; "Reduced motion" ]

(* The phrases to use and to avoid. *)
let copy_section cx (s : C.section) =
  let use = ref [] and avoid = ref [] in
  let it = C.items s in
  need cx s
    (List.length it >= min_copy)
    (Printf.sprintf "Copy lists %d rules; write at least %d." (List.length it) min_copy)
    "The buyers' words to use, the tone, the words to avoid; each citing voices.";
  List.iter
    (fun (i : C.line) ->
      if C.citations i.text = [] then
        cx.add format s.file i.n "Copy rule without a voice or peer ID."
          "Cite the voices whose words or tone it follows, or the peers whose wording it avoids.";
      List.iter
        (fun f ->
          match Text.drop_prefix ~prefix:(f ^ ": ") i.text with
          | None -> ()
          | Some rest ->
              let phrases = quoted rest in
              if phrases = [] then
                cx.add format s.file i.n (f ^ " names no quoted phrase.")
                  ("Write the exact words in quotes: " ^ f ^ ": \"word\", \"two words\" V012.");
              if f = "Use" then use := !use @ phrases else avoid := !avoid @ phrases)
        [ "Use"; "Avoid" ])
    it;
  (!use, !avoid)

let changelog_section cx (s : C.section) =
  List.iter
    (fun (i : C.line) ->
      if not (dated i.text) then
        cx.add format s.file i.n "Changelog entry does not start with a date."
          "Write: - YYYY-MM-DD: <what changed, which batch, what was kept>.")
    (C.items s)

(* Open questions, by section and table row: how many. *)
let open_questions cx (doc : C.t) =
  let n = ref 0 in
  List.iter
    (fun (s : C.section) ->
      List.iter
        (fun (l : C.line) ->
          match Text.find l.text "Open: " with
          | None -> ()
          | Some at ->
              let q = String.sub l.text (at + 6) (String.length l.text - at - 6) in
              if String.trim q <> "" then (
                let where, q =
                  if String.starts_with ~prefix:"|" l.text then
                    let first = match Md.cells l.text with c :: _ -> c | [] -> "" in
                    ( s.name ^ " row " ^ Md.quote first,
                      match String.index_opt q '|' with Some k -> String.sub q 0 k | None -> q )
                  else (s.name, q)
                in
                cx.add open_ s.file l.n
                  ("Open question in " ^ where ^ ": " ^ Md.preview q)
                  "Get the answer from the owner or a source, then replace the line with the \
                   decision.";
                incr n))
        s.lines)
    doc.order;
  !n

(* Evidence: citations exist in the research this page stands on, and spread across it. The voices,
   peers and platforms cited. *)
let evidence_of cx ~page_file ~(voices : (R.Id.t, R.voice) Hashtbl.t) ~peers (doc : C.t) =
  let cited_voices = ref 0 and cited_peers = ref 0 in
  let platforms = Hashtbl.create 8 in
  (if Hashtbl.length voices = 0 && Hashtbl.length peers = 0 then
     cx.add evidence page_file 1 "The concept has no research to stand on."
       "Collect research first (lfm skills research); the concept cites it by ID."
   else
     let cited = Hashtbl.create 64 in
     List.iter
       (fun (s : C.section) ->
         let from_site = s.file <> page_file in
         List.iter
           (fun (l : C.line) ->
             List.iter
               (fun (id : R.Id.t) ->
                 let voice = Hashtbl.find_opt voices id in
                 if from_site && id.layer <> R.Site then
                   cx.add evidence s.file l.n
                     (Printf.sprintf "The site's concept cites %s, one page's research."
                        (R.Id.to_string id))
                     "A section every page shares cites the site's research (SV, SP IDs) in \
                      _research/."
                 else if voice = None && not (Hashtbl.mem peers id) then
                   cx.add evidence s.file l.n
                     (R.Id.to_string id ^ " does not exist in the research this page stands on.")
                     "Cite only IDs present in research/ or the site's _research/; never cite from \
                      memory."
                 else if not (Hashtbl.mem cited id) then (
                   Hashtbl.replace cited id ();
                   match voice with
                   | Some v ->
                       incr cited_voices;
                       Hashtbl.replace platforms (Utf8.lowercase v.platform) ()
                   | None -> incr cited_peers))
               (C.citations l.text))
           s.lines)
       doc.order;
     let total_platforms = Hashtbl.create 8 in
     Hashtbl.iter
       (fun _ (v : R.voice) -> Hashtbl.replace total_platforms (Utf8.lowercase v.platform) ())
       voices;
     let nv = Hashtbl.length voices and np = Hashtbl.length peers in
     let want = min 20 ((nv + 2) / 3) in
     if !cited_voices < want then
       cx.add evidence page_file 1
         (Printf.sprintf "The concept cites %d of %d voices; cite at least %d." !cited_voices nv
            want)
         "Ground every section in the voices that support it; a few quotes cannot represent the \
          buyers.";
     let want = min 3 (Hashtbl.length total_platforms) in
     if Hashtbl.length platforms < want then
       cx.add evidence page_file 1
         (Printf.sprintf "Cited voices come from %d platforms; the research has %d."
            (Hashtbl.length platforms) (Hashtbl.length total_platforms))
         "Draw on voices from several platforms so one community does not stand for all buyers.";
     let want = min 5 np in
     if !cited_peers < want then
       cx.add evidence page_file 1
         (Printf.sprintf "The concept cites %d of %d peers; cite at least %d." !cited_peers np want)
         "The axes compare with the market; cite the peers each market position rests on.");
  (!cited_voices, !cited_peers, Hashtbl.length platforms)

(* Generator defaults in the declared visual system: stock accents, warm-light grounds, no readable
   pair. *)
let palette_defaults cx (s : C.section) =
  let rows, _ = C.table s [ "Role"; "Color"; "Source" ] in
  let cs =
    List.filter_map
      (fun (r : C.row) ->
        match r.cells with
        | [ _; hex; _ ] -> (
            match Color.hex hex with
            | None -> None
            | Some c ->
                (match Stock.nearest Stock.accents c with
                | Some n ->
                    cx.add defaults s.file r.rn
                      (hex ^ " is " ^ n.name ^ ", the stock generator accent.")
                      "Take the accent from the research: what the buyers photograph, the \
                       subject's real materials."
                | None -> ());
                if Color.warm_light c then
                  cx.add ground s.file r.rn
                    (hex ^ " is a prohibited warm-light palette color.")
                    "Use white, cool or neutral grey, dark, or a saturated color from the subject.";
                Some c)
        | _ -> None)
      rows
  in
  let best = ref 0. in
  List.iteri
    (fun i a ->
      List.iteri (fun j b -> if j > i then best := Float.max !best (Color.contrast a b)) cs)
    cs;
  if List.length cs >= 2 && !best < 4.5 then
    cx.add defaults s.file s.line
      (Printf.sprintf
         "No two palette colors reach 4.5:1 contrast (best %.1f:1), so no text color is readable."
         !best)
      "Declare a text and a ground color with at least 4.5:1 contrast."

(* Generator defaults in the type: display faces from the roster, stock sans everywhere. *)
let type_defaults cx (s : C.section) =
  let rows, _ = C.table s [ "Role"; "Family"; "Source" ] in
  let three = List.filter (fun (r : C.row) -> List.length r.cells = 3) rows in
  let generic = ref 0 in
  List.iter
    (fun (r : C.row) ->
      let fam = Stock.first_family (List.nth r.cells 1) in
      if Stock.display fam then
        cx.add defaults s.file r.rn
          (String.trim (List.hd (String.split_on_char ',' (List.nth r.cells 1)))
          ^ " is on the generator display roster.")
          "Choose a face from the subject's world or the buyers' own artifacts.";
      if Stock.generic_sans fam then incr generic)
    three;
  if three <> [] && !generic = List.length three then
    cx.add defaults s.file s.line "Every role uses a stock sans."
      "Give display a typeface chosen for this subject; a stock sans may stay for body text."

let imagery_defaults cx (s : C.section) =
  match C.field s "None" with
  | Some (v, n) when v <> "" ->
      cx.add defaults s.file n "The page plans no imagery."
        "A modern page carries its concept in pixels and motion; plan at least the images that \
         prove and explain."
  | _ -> ()

(* Template placeholders anywhere. *)
let placeholders cx (doc : C.t) =
  List.iter
    (fun (s : C.section) ->
      List.iter
        (fun (l : C.line) ->
          match placeholder l.text with
          | Some m ->
              cx.add format s.file l.n
                ("Template placeholder " ^ m ^ " left in the concept.")
                "Replace it with the decision itself."
          | None -> ())
        s.lines)
    doc.order

(* Every research ID the page can cite: its voices (with what they say) and its peers. *)
let research_ids (research : RC.stack) =
  let voices = Hashtbl.create 64 and peers = Hashtbl.create 32 in
  List.iter
    (fun (l : RC.layer) ->
      Option.iter
        (fun (v : R.voices) ->
          List.iter (fun (e : R.voice) -> Hashtbl.replace voices e.id e) v.entries)
        l.voices;
      Option.iter
        (fun (c : R.competitors) ->
          List.iter (fun (p : R.peer) -> Hashtbl.replace peers p.id ()) c.entries)
        l.competitors)
    (Option.to_list research.site @ [ research.page ]);
  (voices, peers)

let check ~page_file ~(research : RC.stack) ~intensity ?(source : source option) (doc : C.t) =
  let findings = ref [] in
  let add rule file line message hint =
    findings := Rule.at rule file ~line message ~fix:hint :: !findings
  in
  (* A relative link in a fact or a Source cell must name a file inside the site. *)
  let sourced ~(file : string) ~line text =
    let cited = C.citations text <> [] || Text.contains text "http" in
    List.fold_left
      (fun ok target ->
        match (local_path target, source) with
        | None, _ | _, None -> ok
        | Some (Error ()), Some _ ->
            add format file line
              ("Source outside the site: " ^ target)
              "Link an existing file inside the site.";
            ok
        | Some (Ok path), Some exists ->
            if exists ~file path then true
            else (
              add format file line
                ("Source missing or inaccessible: " ^ path)
                "Link an existing file inside the site.";
              ok))
      cited (local_links text)
  in
  let cx = { add; sourced; intensity } in
  let voices, peers = research_ids research in
  (* Each section's check, in the concept's order; a missing section is reported by the parse. *)
  let on name f default = match C.find doc name with Some s -> f s | None -> default in
  on "Voices" (voices_section cx) ();
  on "Buyer" (buyer_section cx) ();
  on "Decision path" (path_section cx) ();
  on "Mechanism" (mechanism_section cx) ();
  on "Offer" (offer_section cx) ();
  on "Facts" (facts_section cx) ();
  on "Axes" (axes_section cx) ();
  let spark = Hashtbl.create 16 in
  on "Sparks" (sparks_section cx spark) ();
  let chosen = on "Directions" (directions_section cx) "" in
  on "Concept" (concept_section cx spark) ();
  let planned_media = on "Spine" (spine_section cx) 0 in
  let colors = on "Palette" (palette_section cx) [] in
  let families = on "Type" (type_section cx) [] in
  on "Form" (form_section cx) ();
  let imagery = on "Imagery" (imagery_section cx ~planned_media) 0 in
  on "Motion" (motion_section cx) ();
  let use, avoid = on "Copy" (copy_section cx) ([], []) in
  on "Changelog" (changelog_section cx) ();
  let open_questions = open_questions cx doc in
  let cited_voices, cited_peers, platforms = evidence_of cx ~page_file ~voices ~peers doc in
  on "Palette" (palette_defaults cx) ();
  on "Type" (type_defaults cx) ();
  on "Imagery" (imagery_defaults cx) ();
  placeholders cx doc;
  let line_of (d : Diagnostic.t) =
    match d.location with Some { at = Some p; _ } -> p.line | _ -> 0
  in
  ( List.stable_sort (fun a b -> compare (line_of a) (line_of b)) (List.rev !findings),
    {
      chosen;
      voices = cited_voices;
      peers = cited_peers;
      platforms;
      colors;
      families;
      imagery;
      open_questions;
      use;
      avoid;
      art = [];
    } )

(* ── Deliverables: each product the page sells, planned like the page ── *)

let min_struck = 2

(* The ### blocks of the Deliverables section: each name (lowercased) with its line and lines. *)
let deliverable_blocks (s : C.section) =
  List.fold_left
    (fun acc (l : C.line) ->
      match Text.drop_prefix ~prefix:"### " l.text with
      | Some name -> (String.lowercase_ascii (String.trim name), l.n, []) :: acc
      | None -> ( match acc with (n, at, ls) :: rest -> (n, at, l :: ls) :: rest | [] -> acc))
    [] s.lines
  |> List.rev_map (fun (n, at, ls) -> (n, at, List.rev ls))

let arrow_struck = "\xe2\x86\x92 struck:"

(* A field of a deliverable block: [Label: value], with its line. *)
let block_field lines label =
  List.find_map
    (fun (l : C.line) ->
      Option.map (fun v -> (String.trim v, l.n)) (Text.drop_prefix ~prefix:(label ^ ":") l.text))
    lines

(* The art an [Art:] line decides: its source, by the first source word it names; "none" with a
   reason after it. *)
let art_of v =
  let v = String.lowercase_ascii v in
  let words =
    String.split_on_char ' '
      (String.map
         (fun c ->
           if c = ',' || c = ':' || c = '(' || c = ')' || c = '.' || c = ';' then ' ' else c)
         v)
  in
  if String.starts_with ~prefix:"none" v then
    if String.length (String.trim (String.sub v 4 (String.length v - 4))) >= 8 then Some No_art
    else None
  else
    List.find_map
      (function
        | "drawn" -> Some Drawn
        | "owner" | "owner's" -> Some Owner
        | "licensed" | "licence" | "license" -> Some Licensed
        | "generated" -> Some Generated
        | _ -> None)
      words

let arts (doc : C.t) =
  match C.find doc "Deliverables" with
  | None -> []
  | Some s ->
      List.filter_map
        (fun (name, _, lines) ->
          Option.bind (block_field lines "Art") (fun (v, _) ->
              Option.map (fun a -> (name, a)) (art_of v)))
        (deliverable_blocks s)

let deliverable_findings ~kinds ~page_file ~last (doc : C.t) =
  let found = ref [] in
  let add file line message fix = found := Rule.at deliverables file ~line message ~fix :: !found in
  let title k = String.capitalize_ascii k in
  (match (kinds, C.find doc "Deliverables") with
  | [], _ -> ()
  | _, None ->
      List.iter
        (fun k ->
          add page_file last
            (Printf.sprintf "The page sells a %s that concept.md does not plan." k)
            (Printf.sprintf
               "Add ## Deliverables after Copy with ### %s: Spark (cite a voice), Device, Art, \
                Better (cite research) and two struck obvious versions."
               (title k)))
        kinds
  | _, Some s ->
      let blocks = deliverable_blocks s in
      List.iter
        (fun k ->
          match List.find_opt (fun (n, _, _) -> n = k) blocks with
          | None ->
              add s.file s.line
                (Printf.sprintf "Deliverables plans no %s." (title k))
                (Printf.sprintf
                   "Add ### %s with its Spark, Device, Art, Better and struck versions." (title k))
          | Some (_, at, lines) ->
              let field label =
                List.find_map
                  (fun (l : C.line) ->
                    Option.map
                      (fun v -> (String.trim v, l.n))
                      (Text.drop_prefix ~prefix:(label ^ ":") l.text))
                  lines
              in
              (match field "Spark" with
              | Some (v, n) when C.ids v `Voice = [] ->
                  add s.file n "The Spark cites no voice."
                    "The organizing idea comes from a detail of the buyer's world: cite the voice \
                     it comes from."
              | Some _ -> ()
              | None ->
                  add s.file at
                    (Printf.sprintf "%s has no Spark." (title k))
                    "Spark: the one idea that organizes the product, from a detail a buyer named \
                     (cite the voice).");
              (match field "Device" with
              | Some (v, _) when String.length v >= 12 -> ()
              | Some (_, n) ->
                  add s.file n "The Device names no mark."
                    "Name the visual mark that recurs on every page, drawn from the Spark, so one \
                     page alone identifies the product."
              | None ->
                  add s.file at
                    (Printf.sprintf "%s has no Device." (title k))
                    "Device: the visual mark that recurs on every page, drawn from the Spark, so \
                     one page alone identifies the product.");
              (match field "Art" with
              | Some (v, _) when art_of v <> None -> ()
              | Some (_, n) ->
                  add s.file n "Art names no source."
                    "Say what the pictures are and where they come from: drawn (by you, as SVG or \
                     raster), the owner's, licensed (with the licence beside the files) or \
                     generated (with an image model); or none: and why the product needs none."
              | None ->
                  add s.file at
                    (Printf.sprintf "%s has no Art line." (title k))
                    "Art: what the pictures are and where they come from (drawn, the owner's, \
                     licensed or generated), or none: and why.");
              (match field "Better" with
              | Some (v, n) when C.citations v = [] ->
                  add s.file n "Better cites no research."
                    "Name what buyers miss in the products they have, citing their voices or the \
                     peers."
              | Some _ -> ()
              | None ->
                  add s.file at
                    (Printf.sprintf "%s has no Better line." (title k))
                    "Better: what buyers miss in the products they have now, cited.");
              let struck =
                List.filter
                  (fun (l : C.line) ->
                    String.starts_with ~prefix:"- " l.text
                    &&
                    match Text.find l.text arrow_struck with
                    | Some i ->
                        let r = i + String.length arrow_struck in
                        String.trim (String.sub l.text r (String.length l.text - r)) <> ""
                    | None -> false)
                  lines
              in
              if List.length struck < min_struck then
                add s.file at
                  (Printf.sprintf "%s strikes %d obvious versions; strike at least %d." (title k)
                     (List.length struck) min_struck)
                  "List the versions anyone would make first, each as - <version> \xe2\x86\x92 \
                   struck: <why>, before the one you build.")
        kinds);
  List.rev !found

(* A page's concept.md, over its site's when there is one: the parse of both, the sections the merged
   concept misses, and the checks. Findings of the site's file repeat for every page; the caller
   reports each once. *)
let run ~research ~intensity ?source ?(deliverables = []) ~page:(page_file, page_text) ?site () =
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
  let ds, summary = check ~page_file ~research ~intensity ?source doc in
  let summary = { summary with art = arts doc } in
  ( at page_file page_problems @ site_problems
    @ at page_file (C.missing doc ~last_line:last)
    @ ds
    @ deliverable_findings ~kinds:deliverables ~page_file ~last doc,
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
    List.iter (fun f -> Printf.bprintf p "- %s: x\n" f) R.peer_fields
  done;
  fst
    (RC.read ~today:(today ()) ~layer:R.Page ~dir:"research" ~voices:(Buffer.contents v)
       ~competitors:(Buffer.contents p) ())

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

| Image | Job | Art direction | Source |
| --- | --- | --- | --- |
| fridge rota | protagonist | phone photo at night V005 | generated |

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

let%fixture check_text ?(research = { RC.site = None; page = fixture_research () })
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

let%test "open questions are listed, by section and by table row" =
  let ((_, s) as r) =
    check_text (replace good "Price: 19 EUR, once" "Price: Open: the owner sets it")
  in
  let ((_, rs) as row) =
    check_text
      (replace good "| phone photo at night V005 | generated |"
         "| phone photo at night V005 | Open: the owner photographs it |")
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
              page = { layer = R.Page; dir = "research"; voices = None; competitors = None };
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
      ( "| Image | Job | Art direction | Source |\n\
         | --- | --- | --- | --- |\n\
         | fridge rota | protagonist | phone photo at night V005 | generated |",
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

let%test "a changelog date is a real day" =
  dated "2026-10-18: first concept"
  && (not (dated "2026-13-45: first concept"))
  && (not (dated "2026-02-30: first concept"))
  && not (dated "2026-10-18:  first concept")

let%test "quoted phrases stop where the explanation starts" =
  quoted {|"full-text body search"; say "FTS5 local search"|} = [ "full-text body search" ]
  && quoted
       "\xe2\x80\x9cfull-text body search\xe2\x80\x9d V030; say \xe2\x80\x9cFTS5 local \
        search\xe2\x80\x9d"
     = [ "full-text body search" ]
  && List.length (quoted "\"one\", \xe2\x80\x9ctwo\xe2\x80\x9d; \"three\" V030") = 3
  && quoted "\xe2\x80\x9eeins\xe2\x80\x9c, \xc2\xabdeux\xc2\xbb sagt man" = [ "eins"; "deux" ]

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
          (replace planned "| fridge rota | protagonist | phone photo at night V005 | generated |\n"
             ""))
       (Some format) "plans media in 1 section, the Imagery table 0 images"

let%test
    "site and page IDs: SV and SP cite the site's research, and a site's concept cites only them" =
  let site_l, _ =
    RC.read ~today:(today ()) ~layer:R.Site ~dir:"_research"
      ~voices:
        "# Human voices: S\n\n\
         ## Batch 2026-10-17 \xc2\xb7 from zero \xc2\xb7 queries: \"q\" \xc2\xb7 unreachable: none\n\n\
         ### SV001 \xc2\xb7 Reddit \xc2\xb7 buyer \xc2\xb7 posted unknown \xc2\xb7 fetched \
         2026-10-17 \xc2\xb7 via fetch\n\
         > site voice\n\
         <https://example.com/s>\n"
      ()
  in
  let research = { RC.site = Some site_l; page = fixture_research () } in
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
      ~research:{ RC.site = None; page = fixture_research () }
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
          ~research:{ RC.site = None; page = fixture_research () }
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
