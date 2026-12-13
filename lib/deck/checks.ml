open Lfm_base
module M = Lfm_lang.Markdown

(* The marks lfm itself sets (bullets, checkboxes, dashes): never an emoji finding. *)
let marks = "•–◦·☐☒□■◆—"
let at (d : Source.t) line = Diagnostic.file ~line d.file
let empty (s : Slide.t) = s.title = [] && s.body = []

(* deck.design: what a slide shows and how sharp, the pace, the planned count. *)
let design (d : Source.t) ~(design : Design.t)
    ~(pictures : (string, Lfm_office.Images.picture) Hashtbl.t) =
  let out = ref [] in
  let add line message fix =
    out := Rule.report Deck_rules.design ~at:(at d line) message ~fix :: !out
  in
  let count = List.length d.slides in
  if d.planned > 0 && count <> d.planned then
    add 1
      (Printf.sprintf "The deck has %d slides; its front matter plans %d." count d.planned)
      "Change slides to the count you mean, or leave it out.";
  List.iter
    (fun (s : Slide.t) ->
      if not (empty s) then begin
        if s.title = [] then
          add s.line
            (Printf.sprintf "Slide %d has no title." s.n)
            "Start every slide with a ## heading: screen readers, the outline and the buyer's \
             slide list name slides by it.";
        let n = Source.words s.body in
        if n > 60 then
          add s.line
            (Printf.sprintf "Slide %d shows %d words." s.n n)
            "A slide the audience reads is a document; keep it under 60 words and say the rest \
             from the notes.";
        List.iter
          (fun (b : M.block) ->
            match b.kind with
            | List { items; _ } when List.length items > 7 ->
                add b.line
                  (Printf.sprintf "Slide %d lists %d points." s.n (List.length items))
                  "Keep a slide to seven points or fewer; split it."
            | Table t when List.length t.align > 6 || List.length t.rows > 8 ->
                add b.line
                  (Printf.sprintf "Slide %d has a table of %d columns and %d rows." s.n
                     (List.length t.align) (List.length t.rows))
                  "Keep tables on slides to six columns and eight rows; the rest belongs in a \
                   handout."
            | _ -> ())
          s.body;
        Source.walk
          (fun (b : M.block) ->
            match b.kind with
            | Image fig -> (
                if String.trim fig.alt = "" then
                  add b.line
                    (Printf.sprintf "Image %s has no description." fig.src)
                    "Describe it in the brackets: ![Escape plan with both exits](images/plan.png); \
                     screen readers and PowerPoint's accessibility check read it.";
                (* A 1080p projector shows the slide's 13.3 inches in 1920 pixels: 144 per inch. *)
                match Hashtbl.find_opt pictures fig.src with
                | Some p when p.px > 0 && p.py > 0 ->
                    let box = Design.picture design ~px:p.px ~py:p.py in
                    let ppi = float_of_int p.px /. (box.w /. 72.) in
                    if ppi < 144. then
                      add b.line
                        (Printf.sprintf "%s shows at %.0f pixels per inch on its slide." fig.src ppi)
                        (Printf.sprintf
                           "Use a picture at least %.0f pixels wide, so it stays sharp on a 1080p \
                            projector."
                           (Float.ceil (box.w /. 72. *. 144.)))
                | _ -> ())
            | _ -> ())
          s.body
      end)
    d.slides;
  if d.minutes > 0 && count > 0 then begin
    let per = float_of_int d.minutes /. float_of_int count in
    if per < 0.5 then
      add 1
        (Printf.sprintf "%d slides in %d minutes leave %.0f seconds a slide." count d.minutes
           (per *. 60.))
        "Plan at least half a minute a slide; merge slides or plan more time."
  end;
  List.rev !out

(* Game-show and quiz brands whose owners enforce their marks: Go's list, exactly. *)
let brands =
  [
    "jeopardy";
    "family feud";
    "wheel of fortune";
    "kahoot";
    "who wants to be a millionaire";
    "wer wird millionär";
    "pictionary";
    "scrabble";
    "monopoly";
    "trivial pursuit";
    "bingo blitz";
    "price is right";
  ]

let word_at s i =
  i >= 0
  && i < String.length s
  &&
  let c, _ = Utf8.decode s i in
  c = Char.code '_' || Utf8.word c

let trademark s =
  let low = Utf8.lowercase s in
  let shown = if String.length low = String.length s then s else low in
  let n = String.length low in
  let rec scan i =
    if i >= n then None
    else
      let hit =
        if i > 0 && word_at low (Utf8.prev low i) then None
        else
          List.find_opt
            (fun b ->
              let e = i + String.length b in
              Text.at low i b && not (word_at low e))
            brands
      in
      match hit with
      | Some b -> Some (String.sub shown i (String.length b))
      | None -> scan (i + snd (Utf8.decode low i))
  in
  scan 0

(* deck.content: sample text, brands, quiz answers, and the notes for the planned minutes. *)
let content (d : Source.t) =
  let out = ref [] in
  let add line message fix =
    out := Rule.report Deck_rules.content ~at:(at d line) message ~fix :: !out
  in
  let seen = Hashtbl.create 8 in
  List.iter
    (fun (line, text) ->
      List.iter
        (fun (i : M.issue) ->
          if not (Hashtbl.mem seen (line, i.message)) then begin
            Hashtbl.replace seen (line, i.message) ();
            add line i.message i.hint
          end)
        (M.sample ~marks text);
      match trademark text with
      | Some m ->
          add line
            (Printf.sprintf "%s is a trademark." (Text.quote m))
            "Name the game generically, such as quiz board or family quiz; shops take listings \
             down for brand names."
      | None -> ())
    (Source.texts d);
  let notes = ref 0 in
  List.iter
    (fun (s : Slide.t) ->
      if not (empty s) then begin
        (match s.quiz with
        | Some ({ kind = List { items; _ }; _ } as q) when List.length items > 6 ->
            add q.line
              (Printf.sprintf "The question on slide %d has %d answers." s.n (List.length items))
              "Offer two to six answers."
        | _ -> ());
        if s.notes <> [] then notes := !notes + Source.words s.notes
        else if d.minutes > 0 && s.layout <> Cover && s.layout <> Section then
          add s.line
            (Printf.sprintf "Slide %d has no speaker notes." s.n)
            "Add ::: notes with what the presenter says; a deck sold to present is bought for its \
             notes."
      end)
    d.slides;
  (* People speak about 130 words a minute. Questions, a quiz and talk fill much of a briefing,
     but notes for less than a fifth of its time leave the presenter without words. *)
  if d.minutes > 0 then begin
    let spoken = float_of_int !notes /. 130. in
    if spoken < float_of_int d.minutes *. 0.2 then
      add 1
        (Printf.sprintf "The notes carry about %.0f minutes of speech for a %d minute deck." spoken
           d.minutes)
        "Write what the presenter says and asks, about 130 words a minute, or plan fewer minutes."
  end;
  List.rev !out

(* A translated deck keeps its slides: a presenter switching languages, the quiz sheet and the
   listing's slide count rely on it. *)
let translations (decks : Source.t list) =
  let sorted = List.stable_sort (fun (a : Source.t) b -> compare a.lang b.lang) decks in
  let first = Hashtbl.create 8 in
  List.filter_map
    (fun (d : Source.t) ->
      match Hashtbl.find_opt first d.key with
      | None ->
          Hashtbl.replace first d.key d;
          None
      | Some (o : Source.t) ->
          let n = List.length d.slides and m = List.length o.slides in
          let report message =
            Some
              (Rule.report Deck_rules.content ~at:(at d 1) message
                 ~fix:"Translate slide for slide, so every language's deck is the same.")
          in
          if n <> m then
            report
              (Printf.sprintf "%s/%s has %d slides; %s/%s has %d." d.lang d.key n o.lang o.key m)
          else
            let differs =
              List.find_opt
                (fun ((a : Slide.t), (b : Slide.t)) -> a.layout <> b.layout)
                (List.combine d.slides o.slides)
            in
            Option.bind differs (fun ((a : Slide.t), (b : Slide.t)) ->
                report
                  (Printf.sprintf "Slide %d of %s/%s is a %s slide; in %s/%s it is a %s slide." a.n
                     d.lang d.key (Slide.layout_key a.layout) o.lang o.key
                     (Slide.layout_key b.layout))))
    sorted

(* deck.faces: characters a family does not draw, each once per deck at the last line it is on. *)
let coverage (d : Source.t) ~(text : Lfm_office.Sfnt.face option)
    ~(heading : Lfm_office.Sfnt.face option) =
  let missing = Hashtbl.create 8 in
  let scan face line s =
    match face with
    | None -> ()
    | Some (f : Lfm_office.Sfnt.face) ->
        let i = ref 0 in
        while !i < String.length s do
          let c, n = Utf8.decode s !i in
          if c > 0x20 && Uchar.is_valid c && not (Lfm_office.Sfnt.covers f (Uchar.of_int c)) then
            Hashtbl.replace missing (f.family, c) line;
          i := !i + n
        done
  in
  let head = match heading with Some _ -> heading | None -> text in
  let txt = M.plain in
  let blocks bs =
    Source.walk
      (fun (b : M.block) ->
        match b.kind with
        | Heading (_, r) | Title r | Subtitle r -> scan head b.line (txt r)
        | Para r -> scan text b.line (txt r)
        | List { items; _ } ->
            List.iter (fun (i : M.item) -> scan text b.line (txt i.inlines)) items
        | Table t ->
            List.iter (fun c -> scan head b.line (txt c)) t.head;
            List.iter (List.iter (fun c -> scan text b.line (txt c))) t.rows
        | Form fs | Signature fs ->
            List.iter
              (fun (f : M.field) ->
                scan text b.line (txt f.label);
                scan text b.line (txt f.value))
              fs
        | Image _ | Page_break | Ornament | Box _ | Columns _ -> ())
      bs
  in
  scan head 1 d.title;
  List.iter
    (fun (s : Slide.t) ->
      scan head s.line (txt s.title);
      scan text s.line (txt s.sub);
      blocks s.body;
      blocks s.notes)
    d.slides;
  Hashtbl.fold (fun (fam, c) line acc -> (fam, c, line) :: acc) missing []
  |> List.sort compare
  |> List.map (fun (fam, c, line) ->
      let ch =
        let b = Buffer.create 4 in
        Buffer.add_utf_8_uchar b (Uchar.of_int c);
        Buffer.contents b
      in
      Rule.report Deck_rules.faces ~at:(at d line)
        (Printf.sprintf "%s does not draw %s (U+%04X)." fam (Text.quote ch) c)
        ~fix:
          "Apps fill it in from another font, which shows; write it differently or pick a font \
           that has it.")

(* deck.theme: the colours on white and the tint; the accent once, under the cover's white title,
   where it matters most. *)
let theme (t : Lfm_office.Theme.t) ~concept ~line =
  let at = Diagnostic.file ~line concept in
  let colours =
    List.filter
      (fun m -> not (String.starts_with ~prefix:"The accent " m))
      (Lfm_office.Theme.color_problems t)
  in
  List.map (fun m -> Rule.report Deck_rules.theme ~at m ~fix:Lfm_office.Theme.design_hint) colours
  @
  let c = Lfm_office.Theme.contrast t.accent "#FFFFFF" in
  if c < 4.5 then
    [
      Rule.report Deck_rules.theme ~at
        (Printf.sprintf
           "The cover's white title on the accent %s has a contrast of %.1f:1; it needs 4.5:1."
           t.accent c)
        ~fix:
          "Darken the accent in the concept's Look; titles and links in it need 4.5:1 on white too.";
    ]
  else []

(* ── Tests ── *)

let%fixture deck ?(minutes = "") ?(lang = "en") ?(key = "briefing") body =
  fst
    (Source.read ~key ~lang
       ~file:(lang ^ "/" ^ key ^ ".md")
       ("---\ntitle: Briefing\n"
       ^ (if minutes = "" then "" else "minutes: " ^ minutes ^ "\n")
       ^ "---\n" ^ body))

let%fixture msgs ds = List.map (fun (x : Diagnostic.t) -> x.message) ds

let%fixture lora () =
  match Fs.read "../book/data/fonts/Lora-Regular.bin" with
  | Some b -> Result.to_option (Lfm_office.Sfnt.read b)
  | None -> None

let%fixture briefing lang =
  match Fs.read ("testdata/briefing/" ^ lang ^ "/briefing.md") with
  | Some text -> fst (Source.read ~key:"briefing" ~lang ~file:(lang ^ "/briefing.md") text)
  | None -> failwith "no briefing"

let%fixture briefing_theme () =
  match Fs.read "testdata/briefing/concept.md" with
  | Some text -> Lfm_office.Theme.resolve (fst (Plan.read text)).look
  | None -> failwith "no concept"

let%fixture escape_plan () =
  let p =
    match Fs.read "testdata/briefing/images/escape-plan.png" with
    | Some bytes ->
        {
          Lfm_office.Images.src = "images/escape-plan.png";
          bytes;
          ext = "png";
          px = 1800;
          py = 1000;
        }
    | None -> failwith "no picture"
  in
  let h = Hashtbl.create 1 in
  Hashtbl.replace h p.src p;
  h

let%fixture made () =
  let face = lora () in
  Design.make (briefing_theme ()) ~text:face ~heading:face

let%test "the briefing is clean: design, content, faces, theme and its translation" =
  let face = lora () in
  let dz = made () in
  let en = briefing "en" and de = briefing "de" in
  face <> None
  && List.for_all
       (fun d ->
         design d ~design:dz ~pictures:(escape_plan ()) = []
         && content d = []
         && coverage d ~text:face ~heading:None = [])
       [ en; de ]
  && translations [ en; de ] = []
  && theme (briefing_theme ()) ~concept:"concept.md" ~line:15 = []

let%test "what a slide shows too much of is a design warning; a slide in bounds is quiet" =
  let long = String.concat " " (List.init 61 (fun _ -> "word")) in
  let items n = String.concat "\n" (List.init n (fun i -> Printf.sprintf "- point %d" i)) in
  let table cols rows =
    let row = "| " ^ String.concat " | " (List.init cols (fun _ -> "x")) ^ " |" in
    String.concat "\n"
      (row
      :: ("|" ^ String.concat "|" (List.init cols (fun _ -> "---")) ^ "|")
      :: List.init rows (fun _ -> row))
  in
  msgs
    (design
       ( deck
           ("## A\n\n" ^ long ^ "\n---\nNo title\n---\n## B\n\n" ^ items 8 ^ "\n---\n## C\n\n"
          ^ table 7 2 ^ "\n---\n## D\n\n" ^ items 7 ^ "\n---\n## E\n\n" ^ table 6 8)
       |> fun d -> { d with planned = 9 } )
       ~design:(made ()) ~pictures:(Hashtbl.create 1))
  = [
      "The deck has 6 slides; its front matter plans 9.";
      "Slide 1 shows 61 words.";
      "Slide 2 has no title.";
      "Slide 3 lists 8 points.";
      "Slide 4 has a table of 7 columns and 2 rows.";
    ]

let%test "a picture without a description or too few pixels; the fix names 1680 for full width" =
  let pics = escape_plan () in
  let small =
    {
      (Hashtbl.find pics "images/escape-plan.png") with
      src = "images/small.png";
      px = 900;
      py = 300;
    }
  in
  Hashtbl.replace pics small.src small;
  let found =
    design
      (deck "## A\n\n![](images/escape-plan.png)\n---\n## B\n\n![Plan](images/small.png)\n")
      ~design:(made ()) ~pictures:pics
  in
  List.map (fun (x : Diagnostic.t) -> (x.message, x.fix)) found
  = [
      ( "Image images/escape-plan.png has no description.",
        "Describe it in the brackets: ![Escape plan with both exits](images/plan.png); screen \
         readers and PowerPoint's accessibility check read it." );
      ( "images/small.png shows at 77 pixels per inch on its slide.",
        "Use a picture at least 1680 pixels wide, so it stays sharp on a 1080p projector." );
    ]

let%test "the pace: fewer than half a minute a slide warns" =
  let slides n =
    String.concat "\n---\n" (List.init n (fun i -> Printf.sprintf "## S%d\n\n::: notes\nx\n:::" i))
  in
  msgs (design (deck ~minutes:"2" (slides 5)) ~design:(made ()) ~pictures:(Hashtbl.create 1))
  = [ "5 slides in 2 minutes leave 24 seconds a slide." ]
  && design (deck ~minutes:"2" (slides 4)) ~design:(made ()) ~pictures:(Hashtbl.create 1) = []

let%test "content: brands, filler, many answers, missing notes and notes too short for the minutes"
    =
  msgs
    (content
       (deck ~minutes:"20"
          "# Cover\n\
           ---\n\
           ## Jeopardy night\n\n\
           - [x] a\n\
           - [ ] b\n\
           - [ ] c\n\
           - [ ] d\n\
           - [ ] e\n\
           - [ ] f\n\
           - [ ] g\n\n\
           ::: notes\n\
           Ask John Doe.\n\
           :::\n\
           ---\n\
           ## Plain\n"))
  = [
      "\"Jeopardy\" is a trademark.";
      "\"John Doe\" reads as filler.";
      "The question on slide 2 has 7 answers.";
      "Slide 3 has no speaker notes.";
      "The notes carry about 0 minutes of speech for a 20 minute deck.";
    ]
  && content (deck "# Cover\n---\n## Plain\n") = []

let%test "a brand matches in any case between word boundaries, as written" =
  trademark "Our KAHOOT-style night" = Some "KAHOOT"
  && trademark "Wer wird Millionär?" = Some "Wer wird Millionär"
  && trademark "Monopolys" = None
  && trademark "scrabbled" = None
  && trademark "the price is right" = Some "price is right"
  && trademark "Familyfeud" = None

let%test "translations differ by slide count, else by the first layout that differs" =
  let en = deck ~lang:"en" "# A\n---\n## B\n\nText\n---\n## C\n\n> Quote\n"
  and de = deck ~lang:"de" "# A\n---\n## B\n\n> Zitat\n---\n## C\n\nText\n"
  and fr = deck ~lang:"fr" "# A\n---\n## B\n" in
  msgs (translations [ fr; en; de ])
  = [
      "Slide 2 of en/briefing is a content slide; in de/briefing it is a statement slide.";
      "fr/briefing has 2 slides; de/briefing has 3.";
    ]

let%test "a character a family does not draw is found once, at its last line, notes and titles too"
    =
  let face = lora () in
  msgs
    (coverage (deck "## Title \u{2603}\n\n::: notes\nSay \u{2603}\n:::\n") ~text:face ~heading:None)
  = [ "Lora does not draw \"\u{2603}\" (U+2603)." ]
  && List.map
       (fun (x : Diagnostic.t) -> x.location)
       (coverage
          (deck "## Title \u{2603}\n\n::: notes\nSay \u{2603}\n:::\n")
          ~text:face ~heading:None)
     = [ Some (Diagnostic.file ~line:7 "en/briefing.md") ]

let%test "the accent is reported once, as the cover's white title; a dark accent is quiet" =
  let t = { Lfm_office.Theme.base with accent = "#F4A261" } in
  msgs (theme t ~concept:"concept.md" ~line:15)
  = [ "The cover's white title on the accent #F4A261 has a contrast of 2.1:1; it needs 4.5:1." ]
  && theme { t with accent = "#9C3B22" } ~concept:"concept.md" ~line:15 = []
