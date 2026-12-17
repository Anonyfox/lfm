(* The concept's sections, each checked for its decision in its shape (section 12), and the
   evidence, open questions, defaults and placeholders across them. *)
open Lfm_base
open Concept_rule
open Concept_read
module C = Concept
module Md = Lfm_research.Md
module R = Lfm_research.Research
module RC = Lfm_research.Research_check
module Color = Lfm_palette.Color
module Stock = Lfm_palette.Stock

let plural = Human.plural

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
  let planned_media = ref 0 and plans = ref [] in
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
      let fields =
        List.map String.trim
          (Text.replace_all i.text ~sub:" \xc2\xb7 " ~by:"\000" |> String.split_on_char '\000')
      in
      let value label = List.find_map (fun f -> Text.drop_prefix ~prefix:(label ^ ": ") f) fields in
      let field l = String.trim (Option.value ~default:"" (value l)) in
      plans :=
        { media = field "media"; moment = field "moment"; interaction = field "interaction" }
        :: !plans;
      if rich cx then (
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
  (!planned_media, List.rev !plans)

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

let kinds = String.concat ", " (List.map Image_kind.to_string Image_kind.all)

(* How many images are planned, rows waiting on the owner left out, and each row's kind. *)
let imagery_section cx ~planned_media (s : C.section) =
  let rows, header = C.table s [ "Image"; "Job"; "Art direction"; "Kind"; "Source" ] in
  let none = Option.fold ~none:"" ~some:fst (C.field s "None") in
  need cx s
    (header || none <> "")
    "Imagery needs the table | Image | Job | Art direction | Kind | Source |."
    "Plan every image, its job and its kind; write \"None: <reason>\" only for a deliberately \
     imageless page.";
  let images =
    List.filter_map
      (fun (r : C.row) ->
        match r.cells with
        | [ a; b; c; k; d ] when a <> "" && b <> "" && c <> "" && d <> "" -> (
            ignore (cx.sourced ~file:s.file ~line:r.rn d);
            match Image_kind.of_string k with
            | Some kind -> Some (a, kind)
            | None ->
                cx.add format s.file r.rn
                  (Printf.sprintf "Imagery row %s has the kind %s." (Md.quote a)
                     (if k = "" then "none" else Md.quote k))
                  (Printf.sprintf
                     "Write one of %s in its Kind cell: what the image is, so lfm can hold a \
                      generated image to where the concept plans one."
                     kinds);
                None)
        | _ ->
            cx.add format s.file r.rn
              "Imagery row needs an image, its job, its art direction, its kind and its source."
              (Printf.sprintf
                 "| <image> | <job> | <art direction> | <%s> | <who makes it, and from what> |"
                 (String.concat " or " (List.map Image_kind.to_string Image_kind.all)));
            None)
      rows
  in
  if rich cx && List.length rows < planned_media then
    cx.add format s.file s.line
      (Printf.sprintf "The Spine plans media in %s, the Imagery table %s."
         (plural planned_media "section")
         (plural (List.length rows) "image"))
      "Give every section that brings media its row: what it shows, its job, its art direction, \
       how it is made.";
  ( List.length
      (List.filter
         (fun (r : C.row) -> not (Text.contains (String.concat " " r.cells) "Open: "))
         rows),
    images )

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

(* Open questions, by section and table row, in any file of sections (concept.md, a product's
   plan, listing.md): file, line, message. *)
let questions (doc : C.t) =
  List.concat_map
    (fun (s : C.section) ->
      List.filter_map
        (fun (l : C.line) ->
          match Text.find l.text "Open: " with
          | None -> None
          | Some at ->
              let q = String.sub l.text (at + 6) (String.length l.text - at - 6) in
              if String.trim q = "" then None
              else
                let where, q =
                  if String.starts_with ~prefix:"|" l.text then
                    let first = match Md.cells l.text with c :: _ -> c | [] -> "" in
                    ( s.name ^ " row " ^ Md.quote first,
                      match String.index_opt q '|' with Some k -> String.sub q 0 k | None -> q )
                  else (s.name, q)
                in
                Some (s.file, l.n, "Open question in " ^ where ^ ": " ^ Md.preview q))
        s.lines)
    doc.order

let answer = "Get the answer from the owner or a source, then replace the line with the decision."

let open_questions cx doc =
  let qs = questions doc in
  List.iter (fun (file, line, message) -> cx.add open_ file line message answer) qs;
  List.length qs

let open_findings doc =
  List.map
    (fun (file, line, message) -> Rule.at open_ file ~line message ~fix:answer)
    (questions doc)

(* Evidence: citations exist in the research this page stands on, and spread across it. The voices,
   peers and platforms cited. *)
let evidence_of ?(spread = true) cx ~page_file ~(voices : (R.Id.t, R.voice) Hashtbl.t) ~peers
    (doc : C.t) =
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
     if spread then (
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
           (Printf.sprintf "The concept cites %d of %d peers; cite at least %d." !cited_peers np
              want)
           "The axes compare with the market; cite the peers each market position rests on."));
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

let style cx doc =
  let read name f = match C.find doc name with Some s -> f cx s | None -> [] in
  let colors = read "Palette" palette_section in
  (colors, read "Type" type_section)

let check ?(spread = true) ~page_file ~(research : RC.stack) ~intensity ?(source : source option)
    (doc : C.t) =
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
  let planned_media, spine = on "Spine" (spine_section cx) (0, []) in
  let colors, families = style cx doc in
  on "Form" (form_section cx) ();
  let imagery, images = on "Imagery" (imagery_section cx ~planned_media) (0, []) in
  on "Motion" (motion_section cx) ();
  let use, avoid = on "Copy" (copy_section cx) ([], []) in
  on "Changelog" (changelog_section cx) ();
  let open_questions = open_questions cx doc in
  let cited_voices, cited_peers, platforms = evidence_of ~spread cx ~page_file ~voices ~peers doc in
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
      images;
      open_questions;
      use;
      avoid;
      spine;
      art = [];
    } )
