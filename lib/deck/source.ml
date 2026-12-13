module M = Lfm_lang.Markdown

type t = {
  key : string;
  lang : string;
  file : string;
  title : string;
  minutes : int;
  planned : int;
  attendance : bool;
  slides : Slide.t list;
}

let noun (b : M.block) =
  match b.kind with
  | Para _ -> "a paragraph"
  | Heading _ -> "a heading"
  | Title _ -> "a title"
  | Subtitle _ -> "a subtitle"
  | List _ -> "a list"
  | Table _ -> "a table"
  | Image _ -> "a picture"
  | Page_break -> "a page break"
  | Ornament -> "an ornament"
  | Box _ -> "a box"
  | Columns _ -> "columns"
  | Form _ -> "a form"
  | Signature _ -> "a signature"

let text_like (b : M.block) = match b.kind with Para _ | List _ | Heading _ -> true | _ -> false

(* A slide's title, its layout and its quiz from the blocks between two --- lines (Go's shape). *)
let shape add n ~first (c : M.slide) : Slide.t =
  let title, level, sub, body =
    match c.body with
    | { kind = Title t; _ } :: { kind = Subtitle s; _ } :: rest -> (t, 1, s, rest)
    | { kind = Title t; _ } :: rest -> (t, 1, [], rest)
    | { kind = Heading (lv, t); _ } :: rest -> (t, lv, [], rest)
    | body -> ([], 0, [], body)
  in
  let slide layout ~sub ~body ~quiz =
    { Slide.n; line = c.line; layout; title; title_level = level; sub; body; notes = c.notes; quiz }
  in
  match body with
  | ([] | [ { kind = Para _; _ } ]) when level = 1 ->
      let sub =
        match body with
        | [ { kind = Para p; line; _ } ] ->
            if sub = [] then p
            else begin
              add line
                (Printf.sprintf "Slide %d has a subtitle in ::: title and a paragraph after it." n)
                "A cover or section holds one line under its title: keep the subtitle or the \
                 paragraph.";
              sub
            end
        | _ -> sub
      in
      slide (if first then Cover else Section) ~sub ~body:[] ~quiz:None
  | _ ->
      let layout : Slide.layout =
        match body with
        | [ { kind = Columns { cols = [ _; _ ]; _ }; _ } ] -> Two
        | [ { kind = Image _; _ } ] -> Picture
        | [ { kind = Box _; _ } ] -> Statement
        | _ -> Content
      in
      let quizzes = List.filter Slide.is_quiz body in
      (match List.rev quizzes with
      | _ :: (_ :: _ as more) ->
          add (List.hd quizzes).line
            (Printf.sprintf "Slide %d asks %d questions." n (List.length more + 1))
            "Give every question a slide of its own; only one gets its letters and its answer in \
             the notes."
      | _ -> ());
      let quiz = match List.rev quizzes with q :: _ -> Some q | [] -> None in
      slide layout ~sub ~body ~quiz

(* What a slide cannot hold, as Go's slideProblems reported it, and what Go dropped silently:
   tables and pictures in a box, quizzes whose checkboxes would show the answer, notes that are
   more than talk. *)
let slide_problems add (s : Slide.t) =
  let inside_quiz where (b : M.block) =
    if Slide.is_quiz b then
      add b.line
        (Printf.sprintf "The question on slide %d is inside %s." s.n where)
        "Write a question's answers as a list of their own on the slide; inside a box or columns \
         their checkboxes show which one is right."
  in
  let many = List.length s.body > 1 in
  List.iter
    (fun (b : M.block) ->
      match b.kind with
      | Title _ | Subtitle _ | Form _ | Signature _ | Page_break | Ornament ->
          add b.line
            (Printf.sprintf "Slide %d holds %s, which has no place on a slide." s.n (noun b))
            "Use headings, text, lists, tables, images, quotes and ::: columns on slides; ::: \
             title only opens the first slide."
      | Columns { cols; _ } ->
          if List.length cols = 3 then
            add b.line
              (Printf.sprintf "Slide %d has %d columns." s.n (List.length cols))
              "A slide holds two columns: ::: columns with one +++.";
          if many then
            add b.line
              (Printf.sprintf "Slide %d has columns and more content." s.n)
              "Give the columns a slide of their own, with its title above them.";
          List.iter
            (List.iter (fun (x : M.block) ->
                 if not (text_like x) then
                   add x.line
                     (Printf.sprintf "A column on slide %d holds %s." s.n (noun x))
                     "Columns on slides hold text, headings and lists."
                 else inside_quiz "columns" x))
            cols
      | Image _ ->
          if many then
            add b.line
              (Printf.sprintf "Slide %d has a picture and more content." s.n)
              "Give a picture a slide of its own, with its title; say more in the notes."
      | Heading (lv, _) ->
          if lv < 3 then
            add b.line
              (Printf.sprintf "Slide %d has a second # or ## heading." s.n)
              "Start a new slide with --- for a new title; ### sets a subheading inside a slide."
      | Box xs ->
          List.iter
            (fun (x : M.block) ->
              if not (text_like x) then
                add x.line
                  (Printf.sprintf "A box on slide %d holds %s." s.n (noun x))
                  "Boxes on slides hold text, headings and lists; give a table or picture its own \
                   place on the slide."
              else inside_quiz "a box" x)
            xs
      | Para _ | List _ | Table _ -> ())
    s.body;
  List.iter
    (fun (b : M.block) ->
      match b.kind with
      | Para _ | Heading _ | List _ | Table _ -> ()
      | _ ->
          add b.line
            (Printf.sprintf "The notes of slide %d hold %s." s.n (noun b))
            "Notes hold what the presenter says and asks: text, lists and tables.")
    s.notes;
  if s.title = [] && s.body = [] then
    add s.line (Printf.sprintf "Slide %d is empty." s.n) "Remove the extra --- or write the slide."

let read ~key ~lang ~file text =
  let settings, chunks, found = M.read_slides ~lang text in
  let problems = ref (List.rev found) in
  let add line message hint = problems := { M.line; message; hint } :: !problems in
  let title = ref "" and minutes = ref 0 and planned = ref 0 and attendance = ref false in
  let number (s : M.setting) high what =
    match Lfm_base.Text.natural s.value with
    | Some n when n >= 1 && n <= high -> n
    | _ ->
        add s.line
          (Printf.sprintf "%s is not %s." (Lfm_base.Text.quote s.value) what)
          "Give a whole number, or leave the setting out.";
        0
  in
  List.iter
    (fun (s : M.setting) ->
      match s.key with
      | "title" -> title := s.value
      | "minutes" -> minutes := number s 600 "a speaking time in minutes"
      | "slides" -> planned := number s 500 "a slide count"
      | "attendance" -> (
          match String.lowercase_ascii (String.trim s.value) with
          | "true" | "yes" -> attendance := true
          | "false" | "no" -> attendance := false
          | _ ->
              add s.line
                (Printf.sprintf "%s is not true or false." (Lfm_base.Text.quote s.value))
                "Write attendance: true to print the attendance sheet, false or nothing for none.")
      | k ->
          add s.line
            (Printf.sprintf "Front matter key %s is unknown." (Lfm_base.Text.quote k))
            "Use title, minutes, slides and attendance.")
    settings;
  if !title = "" then
    add 1 "The deck has no title."
      "Start the file with front matter: ---, title: Fire Safety Briefing, ---. The title names \
       the file in every app.";
  let slides = List.mapi (fun i c -> shape add (i + 1) ~first:(i = 0) c) chunks in
  List.iter (slide_problems add) slides;
  let sorted =
    List.stable_sort (fun (a : M.problem) b -> compare a.line b.line) (List.rev !problems)
  in
  ( {
      key;
      lang;
      file;
      title = !title;
      minutes = !minutes;
      planned = !planned;
      attendance = !attendance;
      slides;
    },
    sorted )

let rec walk f (blocks : M.block list) =
  List.iter
    (fun (b : M.block) ->
      f b;
      match b.kind with
      | Box bs -> walk f bs
      | Columns { cols; _ } -> List.iter (walk f) cols
      | _ -> ())
    blocks

let block_texts put (b : M.block) =
  match b.kind with
  | Para r | Heading (_, r) | Title r | Subtitle r -> put b.line r
  | List { items; _ } -> List.iter (fun (i : M.item) -> put b.line i.inlines) items
  | Table t ->
      List.iter (put b.line) t.head;
      List.iter (List.iter (put b.line)) t.rows
  | Form fs | Signature fs ->
      List.iter
        (fun (f : M.field) ->
          put b.line f.label;
          put b.line f.value)
        fs
  | Image { alt; _ } -> put b.line [ M.run alt ]
  | Page_break | Ornament | Box _ | Columns _ -> ()

let texts d =
  let out = ref [] in
  let put line runs =
    let t = M.plain runs in
    if String.trim t <> "" then out := (line, t) :: !out
  in
  put 1 [ M.run d.title ];
  List.iter
    (fun (s : Slide.t) ->
      put s.line s.title;
      put s.line s.sub;
      walk (block_texts put) s.body;
      walk (block_texts put) s.notes)
    d.slides;
  List.rev !out

(* Go's strings.Fields count: runs between white space, no-break spaces included. *)
let count s =
  let n = String.length s in
  let rec go i inword acc =
    if i >= n then acc
    else
      let c, l = Lfm_base.Utf8.decode s i in
      if Lfm_base.Utf8.is_white c then go (i + l) false acc
      else go (i + l) true (if inword then acc else acc + 1)
  in
  go 0 false 0

let words blocks =
  let n = ref 0 in
  walk (block_texts (fun _ runs -> n := !n + count (M.plain runs))) blocks;
  !n

let quizzes d = List.length (List.filter (fun (s : Slide.t) -> s.quiz <> None) d.slides)

let%fixture deck ?(lang = "en") body =
  read ~key:"briefing" ~lang ~file:"en/briefing.md" ("---\ntitle: Briefing\n---\n" ^ body)

let%fixture messages body = List.map (fun (p : M.problem) -> p.message) (snd (deck body))

let%fixture briefing lang =
  match Lfm_base.Fs.read ("testdata/briefing/" ^ lang ^ "/briefing.md") with
  | Some text -> read ~key:"briefing" ~lang ~file:(lang ^ "/briefing.md") text
  | None -> failwith "no briefing"

let%test "the briefing reads clean; its slides take their layout from the content" =
  List.for_all
    (fun lang ->
      let d, ps = briefing lang in
      ps = [] && d.title <> "" && d.minutes = 15 && d.planned = 0
      && List.map (fun (s : Slide.t) -> Slide.layout_key s.layout) d.slides
         = [
             "cover";
             "content";
             "section";
             "two";
             "content";
             "picture";
             "content";
             "statement";
             "content";
             "content";
             "content";
           ]
      && quizzes d = 2
      && List.map
           (fun (s : Slide.t) -> Option.map Slide.answer s.quiz)
           (List.filteri (fun i _ -> i = 8 || i = 9) d.slides)
         = [ Some "B"; Some "C" ])
    [ "en"; "de" ]

let%test "the cover takes its title and the line under it; notes stay with their slide" =
  let d, _ = briefing "en" in
  match d.slides with
  | cover :: second :: _ ->
      M.plain cover.title = "Fire safety at Riverside Bakery"
      && Lfm_base.Text.contains (M.plain cover.sub) "Yearly staff briefing"
      && cover.body = [] && cover.line = 5
      && List.length cover.notes = 1
      && second.title_level = 2 && second.line = 13
  | _ -> false

let%test "front matter: Go's messages for unknown keys, counts that are none and no title" =
  let _, ps =
    read ~key:"b" ~lang:"en" ~file:"b.md" "---\nminutes: 601\nslides: x\nheader: Shop\n---\n## A\n"
  in
  List.map (fun (p : M.problem) -> (p.line, p.message)) ps
  = [
      (1, "The deck has no title.");
      (2, "\"601\" is not a speaking time in minutes.");
      (3, "\"x\" is not a slide count.");
      (4, "Front matter key \"header\" is unknown.");
    ]
  &&
  let d, ps = deck "## A\n" in
  ps = [] && d.minutes = 0

let%test
    "attendance: true or yes asks for the sheet, false or no for none; anything else is a finding" =
  let read_one v =
    read ~key:"b" ~lang:"en" ~file:"b.md" ("---\ntitle: B\nattendance: " ^ v ^ "\n---\n## A\n")
  in
  let on v = match read_one v with d, [] -> d.attendance | _ -> false in
  on "true" && on "yes" && on "Yes"
  && (match read_one "false" with d, [] -> not d.attendance | _ -> false)
  && (match read_one "sometimes" with
    | d, [ p ] ->
        (not d.attendance) && p.line = 3 && p.message = "\"sometimes\" is not true or false."
    | _ -> false)
  && not (fst (deck "## A\n")).attendance

let%test "what a slide cannot hold is reported with Go's messages, at its slide" =
  messages
    "# Cover\n\n\
     ---\n\n\
     ---\n\
     ## Three\n\n\
     ::: columns\n\
     left\n\
     +++\n\
     middle\n\
     +++\n\
     right\n\
     :::\n\
     ---\n\
     ## Signed\n\n\
     ::: form\n\
     Name: Lena\n\
     :::\n\
     ---\n\
     ## Two\n\
     ## Again\n\
     ---\n\
     ## Pic\n\n\
     ![x](images/a.png)\n\n\
     More\n"
  = [
      "Slide 2 is empty.";
      "Slide 3 has 3 columns.";
      "Directive ::: form is unknown here.";
      "Slide 5 has a second # or ## heading.";
      "Slide 6 has a picture and more content.";
    ]

let%test "columns beside content and what columns, boxes and notes cannot hold are found" =
  messages
    "## A\n\n\
     Intro\n\n\
     ::: columns\n\
     | a |\n\
     | - |\n\
     | 1 |\n\
     +++\n\
     - x\n\
     :::\n\
     ---\n\
     ## B\n\n\
     > ![p](images/p.png)\n\n\
     ::: notes\n\
     > a quote\n\
     :::\n"
  = [
      "Slide 1 has columns and more content.";
      "A column on slide 1 holds a table.";
      "A box on slide 2 holds a picture.";
      "The notes of slide 2 hold a box.";
    ]

let%test "a quiz in a box, two on a slide, and a subtitle beside a paragraph are reported" =
  messages
    "::: title\n\
     Quiz night\n\
     At the club\n\
     :::\n\n\
     And a paragraph\n\
     ---\n\
     ## Q\n\n\
     - [x] a\n\
     - [ ] b\n\n\
     Then\n\n\
     - [ ] c\n\
     - [x] d\n\
     ---\n\
     ## R\n\n\
     > - [x] a\n\
     > - [ ] b\n"
  = [
      "Slide 1 has a subtitle in ::: title and a paragraph after it.";
      "Slide 2 asks 2 questions.";
      "The question on slide 3 is inside a box.";
    ]

let%test "a section is a # with at most one paragraph; ### titles a content slide" =
  match
    (fst (deck "## Start\n---\n# Part two\n\nThe line\n---\n# Long\n\nA\n\nB\n---\n### Small\n"))
      .slides
  with
  | [ a; b; c; d ] ->
      a.layout = Content && b.layout = Section
      && M.plain b.sub = "The line"
      && c.layout = Content
      && List.length c.body = 2
      && d.title_level = 3 && d.layout = Content
  | _ -> false

let%test "texts carry notes and titles; words count what a slide shows" =
  let d, _ =
    deck "# Cover line\n\n::: notes\nSay hello\n:::\n---\n## T\n\n- one two\n- three\u{A0}four\n"
  in
  List.map snd (texts d)
  = [ "Briefing"; "Cover line"; "Say hello"; "T"; "one two"; "three\u{A0}four" ]
  && words (List.nth d.slides 1).body = 4
