module M = Lfm_lang.Markdown
module H = Slide_html
module P = Lfm_native.Print
module Paper = Lfm_office.Paper

type pdf = { bytes : string; pages : int; width : float; height : float; scale : float }

type t = {
  slides : pdf;
  notes : (Paper.t * pdf) list;
  quiz : (Paper.t * pdf) list;
  attendance : (Paper.t * pdf) list;
  slide_shot : string;
  notes_shot : string;
}

let esc = H.esc
let base = "https://deck.lfm.invalid/"
let pt_of_mm mm = mm *. 72. /. 25.4

(* ── HTML ── *)

let slides_html c ~lang ~title slides =
  let b = Buffer.create 65536 in
  List.iter (H.slide c b) slides;
  H.document ~lang ~title ~css:"html,body{margin:0;background:#fff}" c (Buffer.contents b)

let notes_css (c : H.ctx) =
  let t = c.design.theme in
  Printf.sprintf
    {|html,body{margin:0;background:#fff}
.np{position:relative;overflow:hidden;margin:0;font-family:%s,serif;color:%s}
.head{position:absolute;top:24pt;font-size:9pt;color:%s}
.frame{position:absolute;overflow:hidden;box-shadow:0 0 0 .5pt %s}
.frame>div{transform-origin:0 0}
|}
    (String.concat "" (String.split_on_char '"' t.text) |> Printf.sprintf "\"%s\"")
    t.ink t.muted t.stroke

let notes_html (c : H.ctx) paper ~lang ~title slides =
  let page = Design.notes_page paper in
  let img = page.image in
  let total = List.length slides and answer = (H.words lang).answer in
  let b = Buffer.create 65536 in
  List.iter
    (fun (s : Slide.t) ->
      Printf.bprintf b {|<section class="np" style="width:%.2fpt;height:%.2fpt">|} page.page_w
        page.page_h;
      Printf.bprintf b {|<div class="head" style="left:%.2fpt">%s · %d / %d</div>|} img.x
        (esc title) s.n total;
      Printf.bprintf b
        {|<div class="frame" style="left:%.2fpt;top:%.2fpt;width:%.2fpt;height:%.2fpt"><div style="transform:scale(%.5f)">|}
        img.x img.y img.w img.h (img.w /. Design.width);
      H.slide c b s;
      Buffer.add_string b "</div></div>";
      H.notes c b paper ~answer s;
      Buffer.add_string b "</section>")
    slides;
  H.document ~lang ~title ~css:(notes_css c) c (Buffer.contents b)

let quizzes slides =
  List.filter_map (fun (s : Slide.t) -> Option.map (fun q -> (s, q)) s.quiz) slides

let quiz_html (c : H.ctx) ~lang ~title slides =
  match quizzes slides with
  | [] -> None
  | qs ->
      let t = c.design.theme and w = H.words lang in
      let css =
        Printf.sprintf
          {|html,body{margin:0;background:#fff}
body{font:12pt/1.45 "%s",serif;color:%s}
h1{font:%s 22pt/1.15 "%s",serif;color:%s;margin:0 0 4mm}
.who{display:flex;gap:10mm;margin:0 0 9mm;color:%s;font-size:10pt}
.who span{flex:1;border-bottom:.5pt solid %s;padding-bottom:6mm}
ol{margin:0;padding-left:7mm}
li.q{margin:0 0 6mm;break-inside:avoid}
.opts{list-style:none;padding:0;margin:2mm 0 0}
.opts li{margin:1.2mm 0}
.ck{display:inline-block;width:.8em;height:.8em;border:.07em solid currentColor;vertical-align:-.08em;margin-right:2mm}
.key table{border-collapse:collapse}
.key td{padding:1.5mm 6mm 1.5mm 0;border-bottom:.5pt solid %s}
|}
          t.text t.ink
          (if t.heading_bold then "700" else "400")
          t.heading
          (if t.heading_accent then t.accent else t.ink)
          t.muted t.muted t.stroke
      in
      let b = Buffer.create 16384 in
      Printf.bprintf b
        {|<section><h1>%s: %s</h1><div class="who"><span>%s</span><span>%s</span></div><ol>|}
        (esc title) (esc w.quiz) (esc w.name) (esc w.date);
      List.iter
        (fun ((s : Slide.t), (q : M.block)) ->
          Buffer.add_string b {|<li class="q">|};
          M.html b (Slide.question s);
          Buffer.add_string b {|<ul class="opts">|};
          (match q.kind with
          | List { items; _ } ->
              List.iteri
                (fun i (it : M.item) ->
                  Printf.bprintf b {|<li><span class="ck"></span>%c. |}
                    (Char.chr (Char.code 'A' + i));
                  M.html b it.inlines;
                  Buffer.add_string b "</li>")
                items
          | _ -> ());
          Buffer.add_string b "</ul></li>")
        qs;
      Printf.bprintf b {|</ol></section><section class="key"><h1>%s</h1><table>|} (esc w.key);
      List.iteri
        (fun i (_, q) ->
          Printf.bprintf b "<tr><td>%d</td><td>%s</td></tr>" (i + 1) (esc (Slide.answer q)))
        qs;
      Buffer.add_string b "</table></section>";
      Some (H.document ~lang ~title ~css c (Buffer.contents b))

(* The attendance sheet's metrics, pt: the quiz sheet's margins, and the heights the CSS below fixes
   so the rows can fill the page without a layout pass to measure it. *)
let sheet_top = pt_of_mm 20.
let sheet_bottom = pt_of_mm 22.
let sheet_side = pt_of_mm 20.
let head_row = pt_of_mm 8.
let sign_row = pt_of_mm 10.

(* Lines a text wraps to at [size] pt in [width] pt, word by word, by the face's advances (0.6 em a
   character without one); [bold] widens it for a face set bolder than measured. *)
let lines ?(bold = false) face ~size ~width s =
  let em c = match face with Some f -> Lfm_office.Sfnt.advance f c | None -> 0.6 in
  let measure w =
    let n = ref 0. in
    let i = ref 0 in
    while !i < String.length w do
      let c = Lfm_base.Utf8.code w !i and l = Lfm_base.Utf8.size w !i in
      n := !n +. em (Uchar.of_int c);
      i := !i + l
    done;
    !n *. size *. if bold then 1.08 else 1.
  in
  let space = measure " " in
  let words = List.filter (( <> ) "") (String.split_on_char ' ' s) in
  let count, _ =
    List.fold_left
      (fun (n, line) w ->
        let ww = measure w in
        if line = 0. then (n, ww)
        else if line +. space +. ww <= width then (n, line +. space +. ww)
        else (n + 1, ww))
      (1, 0.) words
  in
  count

let topics slides =
  List.fold_left
    (fun acc (s : Slide.t) ->
      let t = String.trim (M.plain s.title) in
      if s.layout = Cover || t = "" || List.mem t acc then acc else t :: acc)
    [] slides
  |> List.rev

let attendance_html (c : H.ctx) (paper : Paper.t) ~lang ~title slides =
  let t = c.design.theme and w = H.words lang in
  let text = Lfm_office.Fonts.regular c.fonts t.text
  and heading = Lfm_office.Fonts.regular c.fonts t.heading in
  let width = pt_of_mm paper.width_mm -. (2. *. sheet_side)
  and room = pt_of_mm paper.height_mm -. sheet_top -. sheet_bottom in
  let head = esc title ^ ": " ^ esc w.attendance in
  let h1 =
    float_of_int (lines ~bold:t.heading_bold heading ~size:20. ~width (title ^ ": " ^ w.attendance))
    *. 24.
    +. pt_of_mm 5.
  in
  let field = (width -. pt_of_mm 16.) /. 3. in
  let who =
    float_of_int
      (List.fold_left
         (fun m l -> max m (lines text ~size:10. ~width:field l))
         1 [ w.date; w.trainer; w.place ])
    *. 14.
    +. pt_of_mm 14. +. 0.5
  in
  let ts = topics slides in
  let listed =
    if ts = [] then 0.
    else
      15.6 +. pt_of_mm 2.
      +. List.fold_left
           (fun n s ->
             n +. (float_of_int (lines text ~size:10.5 ~width:(width -. pt_of_mm 6.) s) *. 14.175))
           0. ts
      +. pt_of_mm 7.
  in
  let rows_in free = int_of_float ((free -. head_row -. pt_of_mm 6.) /. sign_row) in
  let here = rows_in (room -. h1 -. who -. listed) in
  let table rows =
    Printf.sprintf
      {|<table class="sign"><colgroup><col class="n"><col></colgroup><thead><tr><th>%s</th><th>%s</th></tr></thead><tbody>%s</tbody></table>|}
      (esc w.name) (esc w.signature)
      (String.concat "" (List.init rows (fun _ -> "<tr><td></td><td></td></tr>")))
  in
  let css =
    Printf.sprintf
      {|html,body{margin:0;background:#fff}
body{font:11pt/1.4 "%s",serif;color:%s}
h1{font:%s 20pt/1.2 "%s",serif;color:%s;margin:0 0 5mm}
.who{display:flex;gap:8mm;margin:0 0 7mm;color:%s;font-size:10pt;line-height:1.4}
.who span{flex:1;border-bottom:.5pt solid %s;padding-bottom:7mm}
h2{font:700 12pt/1.3 "%s",serif;color:%s;margin:0 0 2mm;break-after:avoid}
ul.topics{margin:0 0 7mm;padding-left:6mm;font-size:10.5pt;line-height:1.35}
ul.topics li{margin:0}
table.sign{width:100%%;border-collapse:collapse;table-layout:fixed;margin:0}
.sign col.n{width:55%%}
.sign tr{break-inside:avoid}
.sign th{height:8mm;box-sizing:border-box;padding:0 2mm 1.5mm;text-align:left;vertical-align:bottom;font:700 10pt/1.2 "%s",serif;color:%s;border-bottom:.75pt solid %s}
.sign td{height:10mm;box-sizing:border-box;padding:0;border-bottom:.5pt solid %s}
.sign td+td,.sign th+th{border-left:.5pt solid %s}
|}
      t.text t.ink
      (if t.heading_bold then "700" else "400")
      t.heading
      (if t.heading_accent then t.accent else t.ink)
      t.muted t.muted t.heading t.ink t.heading t.muted t.ink t.stroke t.stroke
  in
  let b = Buffer.create 8192 in
  Printf.bprintf b
    {|<section><h1>%s</h1><div class="who"><span>%s</span><span>%s</span><span>%s</span></div>|}
    head (esc w.date) (esc w.trainer) (esc w.place);
  if ts <> [] then begin
    Printf.bprintf b {|<h2>%s</h2><ul class="topics">|} (esc w.topics);
    List.iter (fun s -> Printf.bprintf b "<li>%s</li>" (esc s)) ts;
    Buffer.add_string b "</ul>"
  end;
  if here >= 15 then Buffer.add_string b (table here ^ "</section>")
  else
    Printf.bprintf b "</section><section><h1>%s</h1>%s</section>" head
      (table (rows_in (room -. h1)));
  H.document ~lang ~title ~css c (Buffer.contents b)

let preview (c : H.ctx) ~lang ~title slides =
  let c = { c with inline = true } in
  let answer = (H.words lang).answer in
  let b = Buffer.create 65536 in
  Printf.bprintf b {|<h1>%s</h1>|} (esc title);
  List.iter
    (fun (s : Slide.t) ->
      Buffer.add_string b {|<div class="deck"><div class="frame">|};
      H.slide c b s;
      Buffer.add_string b {|</div><div class="pnotes">|};
      H.text c b ~size:11. ~width:396. s.notes;
      (match s.quiz with
      | Some q ->
          Printf.bprintf b {|<p style="margin-top:6pt"><strong>%s: %s</strong></p>|} (esc answer)
            (esc (Slide.answer q))
      | None -> ());
      Buffer.add_string b "</div></div>")
    slides;
  H.document ~lang ~title
    ~css:
      {|body{margin:0;padding:24px;background:#f4f4f2;color:#222;font-family:system-ui,sans-serif}
h1{font-size:18px;margin:0 0 24px}
.deck{display:flex;gap:24px;align-items:flex-start;margin:0 0 24px}
.frame{flex:none;width:960px;height:540px;overflow:hidden;box-shadow:0 1px 3px rgba(0,0,0,.25)}
.frame .slide{zoom:.75}
.fill{background:#FFFF00;color:#1E1F22}
.pnotes{font-size:11pt;line-height:1.45;max-width:36em}
.pnotes p{margin:0 0 4pt}
@media (max-width:1000px){.deck{flex-direction:column}.frame{width:480px;height:270px}.frame .slide{zoom:.375}}
|}
    c (Buffer.contents b)

(* ── PDFs ── *)

(* The paper as the layout's viewport at 96 CSS px to the inch, and as the PDF's page. *)
let paper_of (w, h) =
  (* Whole pixels, never fewer than the paper holds: at most one more. *)
  let px v = int_of_float (Float.ceil ((v *. 4. /. 3.) -. 1e-6)) in
  { P.px = (px w, px h); pt = (w, h) }

let ( let* ) = Result.bind

let fixed ?preview_scale c ~lang ~title ~author ~size ~previews html =
  let paper = paper_of size in
  let* out =
    P.pdf ?preview_scale ~files:(H.served c ~base) ~paper
      [ ((), { P.html; base; title; lang; author; subject = ""; outline = []; previews }) ]
  in
  match out with
  | [ (_, Ok (p : P.printed)) ] ->
      let w, h = size in
      Ok
        ( {
            bytes = p.pdf;
            pages = p.pages;
            width = w;
            height = h;
            scale = w /. (float_of_int (fst paper.px) *. 0.75);
          },
          p.previews )
  | [ (_, Error e) ] -> Error e
  | _ -> Error "the PDF writer answered another number of documents"

let shot previews = match previews with (0, jpeg) :: _ -> jpeg | _ -> ""

type deck = {
  dir : string;
  lang : string;
  title : string;
  author : string;
  papers : Paper.t list;
  attendance : bool;
  shown : Slide.t list;
}

(* One print of one deck: what [make_all] spreads over the cores, every deck's at once. *)
type job = Slides | Notes of Paper.t | Quiz of Paper.t * string | Attendance of Paper.t

type made =
  | Slides_pdf of pdf * (int * string) list
  | Notes_pdf of Paper.t * pdf * (int * string) list
  | Quiz_pdf of Paper.t * pdf
  | Attendance_pdf of Paper.t * pdf

let jobs c (d : deck) =
  (Slides :: List.map (fun p -> Notes p) d.papers)
  @ (match quiz_html c ~lang:d.lang ~title:d.title d.shown with
    | None -> []
    | Some html -> List.map (fun p -> Quiz (p, html)) d.papers)
  @ if d.attendance then List.map (fun p -> Attendance p) d.papers else []

(* A flowing sheet on the paper: the quiz sheet, the attendance sheet. *)
let sheet c (d : deck) ~what (paper : Paper.t) html =
  let w = pt_of_mm paper.width_mm and h = pt_of_mm paper.height_mm in
  let* (book : P.book) =
    P.book ~files:(H.files c) ~html ~base:d.dir ~lang:d.lang
      ~title:(d.title ^ " - " ^ what ^ " (" ^ paper.label ^ ")")
      ~author:d.author ~size:(w, h)
      ~margins:{ top = sheet_top; bottom = sheet_bottom; inner = sheet_side; outer = sheet_side }
      ~profile:`Screen ~numbers:false ()
  in
  Ok { bytes = book.pdf; pages = book.pages; width = w; height = h; scale = 1. }

let run c (d : deck) ~first job =
  match job with
  | Slides ->
      let* pdf, sp =
        fixed ~preview_scale:1.5 c ~lang:d.lang ~title:d.title ~author:d.author
          ~size:(Design.width, Design.height) ~previews:[ 0 ]
          (slides_html c ~lang:d.lang ~title:d.title d.shown)
      in
      Ok (Slides_pdf (pdf, sp))
  | Notes paper ->
      let page = Design.notes_page paper in
      let* pdf, previews =
        fixed c ~lang:d.lang
          ~title:(d.title ^ " - Notes (" ^ paper.label ^ ")")
          ~author:d.author ~size:(page.page_w, page.page_h)
          ~previews:(if first then [ 0 ] else [])
          (notes_html c paper ~lang:d.lang ~title:d.title d.shown)
      in
      Ok (Notes_pdf (paper, pdf, previews))
  | Quiz (paper, html) ->
      let* pdf = sheet c d ~what:"Quiz" paper html in
      Ok (Quiz_pdf (paper, pdf))
  | Attendance paper ->
      let* pdf =
        sheet c d ~what:"Attendance" paper
          (attendance_html c paper ~lang:d.lang ~title:d.title d.shown)
      in
      Ok (Attendance_pdf (paper, pdf))

let assemble results =
  let* made =
    List.fold_right
      (fun r acc ->
        let* acc = acc in
        let* m = r in
        Ok (m :: acc))
      results (Ok [])
  in
  match List.find_map (function Slides_pdf (p, sp) -> Some (p, sp) | _ -> None) made with
  | None -> Error "the slides were not printed"
  | Some (slides, sp) ->
      let notes =
        List.filter_map (function Notes_pdf (p, pdf, pv) -> Some (p, pdf, pv) | _ -> None) made
      in
      Ok
        {
          slides;
          notes = List.map (fun (p, pdf, _) -> (p, pdf)) notes;
          quiz = List.filter_map (function Quiz_pdf (p, pdf) -> Some (p, pdf) | _ -> None) made;
          attendance =
            List.filter_map (function Attendance_pdf (p, pdf) -> Some (p, pdf) | _ -> None) made;
          slide_shot = shot sp;
          notes_shot = (match notes with (_, _, pv) :: _ -> shot pv | [] -> "");
        }

let make_all ?(par = Lfm_par.sequential) c decks =
  let all =
    List.concat_map
      (fun (k, d) ->
        List.mapi (fun i j -> (k, d, (match j with Notes _ -> i = 1 | _ -> false), j)) (jobs c d))
      decks
  in
  let done_ = Lfm_par.map ~heavy:true par (fun (k, d, first, j) -> (k, run c d ~first j)) all in
  List.map
    (fun (k, _) ->
      (k, assemble (List.filter_map (fun (k', r) -> if k' == k then Some r else None) done_)))
    decks

let make ?(attendance = false) c ~dir ~lang ~title ~author ~papers slides =
  match make_all c [ ((), { dir; lang; title; author; papers; attendance; shown = slides }) ] with
  | [ (_, r) ] -> r
  | _ -> Error "the prints answered another number of decks"

(* ── Inspection ── *)

let problems t ~slides =
  let mm v = v *. 25.4 /. 72. in
  let paper_off kind (paper : Paper.t) (p : pdf) =
    if
      Float.abs (p.width -. pt_of_mm paper.width_mm) > 2.
      || Float.abs (p.height -. pt_of_mm paper.height_mm) > 2.
    then
      [
        Printf.sprintf "The %s print is %.0f × %.0f mm, not %s." kind (mm p.width) (mm p.height)
          paper.label;
      ]
    else []
  in
  let count what (p : pdf) =
    if p.pages <> slides then
      [ Printf.sprintf "The %s print has %d pages for its %d slides." what p.pages slides ]
    else []
  in
  let shrunk what (p : pdf) =
    if p.scale < 0.995 then
      [
        Printf.sprintf
          "The %s print shrinks the page to %.0f %% to fit the paper: something lays out wider \
           than the page."
          what (p.scale *. 100.);
      ]
    else []
  in
  count "slides" t.slides
  @ (if Float.abs ((t.slides.width /. t.slides.height) -. (Design.width /. Design.height)) > 0.01
     then
       [
         Printf.sprintf "The slides print has slides of %.0f × %.0f pt, not 16:9." t.slides.width
           t.slides.height;
       ]
     else [])
  @ shrunk "slides" t.slides
  @ List.concat_map
      (fun (paper, p) ->
        let what = "notes (" ^ paper.Paper.label ^ ")" in
        count what p @ paper_off "speaker notes" paper p @ shrunk what p)
      t.notes
  @ List.concat_map (fun (paper, p) -> paper_off "quiz" paper p) t.quiz
  @ List.concat_map (fun (paper, p) -> paper_off "attendance" paper p) t.attendance

(* ── Tests ── *)

let%fixture ctx () =
  let faces =
    List.map
      (fun name ->
        let bytes = Option.get (Lfm_base.Fs.read ("../book/data/fonts/" ^ name ^ ".bin")) in
        {
          Lfm_office.Fonts.file = name ^ ".ttf";
          bytes;
          face = Result.get_ok (Lfm_office.Sfnt.read bytes);
        })
      [ "Lora-Regular"; "Lora-Bold"; "Lora-Italic"; "Lora-BoldItalic" ]
  in
  let fonts = { Lfm_office.Fonts.faces; licences = [] } in
  let theme =
    Lfm_office.Theme.resolve
      { Lfm_office.Theme.empty_look with text_font = "Lora"; head_font = "Lora" }
  in
  let face = Lfm_office.Fonts.regular fonts "Lora" in
  {
    H.design = Design.make theme ~text:face ~heading:face;
    fonts;
    pictures = Hashtbl.create 1;
    inline = false;
  }

let%fixture block ?(line = 2) kind = { M.kind; line; center = false }
let%fixture para s = block (Para [ M.run s ])

let%fixture items ?(check = false) l =
  List.map (fun (checked, s) -> { M.level = 0; check; checked; inlines = [ M.run s ] }) l

let%fixture deck () =
  let sentence = "Check the fryer thermostat before the first batch of the day" in
  let quiz =
    block ~line:7
      (List
         {
           ordered = false;
           items = items ~check:true [ (false, "Water"); (true, "A lid"); (false, "Flour") ];
         })
  in
  let slide n layout title ?(sub = []) ?quiz ?(notes = []) body =
    { Slide.n; line = n; layout; title = [ M.run title ]; title_level = 2; sub; body; notes; quiz }
  in
  [
    slide 1 Cover "Fryer Safety" ~sub:[ M.run "A briefing for the kitchen team" ] [];
    slide 2 Content "Every morning"
      ~notes:[ para "Walk the team through each check." ]
      [
        block (List { ordered = false; items = items (List.init 10 (fun _ -> (false, sentence))) });
      ];
    slide 3 Content "A fat fire starts. What do you reach for?" ~quiz
      ~notes:[ para "Never water: it explodes." ]
      [ para "What smothers a fat fire?"; quiz ];
  ]

let%test "the same deck gives the same HTML, every text box marked for the fit" =
  let c = ctx () and d = deck () in
  let all () =
    [
      slides_html c ~lang:"en" ~title:"Fryer Safety" d;
      notes_html c Paper.a4 ~lang:"en" ~title:"Fryer Safety" d;
      Option.get (quiz_html c ~lang:"en" ~title:"Fryer Safety" d);
      preview c ~lang:"en" ~title:"Fryer Safety" d;
    ]
  in
  let first = all () in
  first = all ()
  && List.length
       (String.split_on_char '=' (List.hd first)
       |> List.filter (fun p -> String.ends_with ~suffix:"data-fit" p))
     = 6
  && quiz_html c ~lang:"en" ~title:"x" [ List.hd d ] = None

let%test "the quiz sheet speaks the deck's language, English where lfm has no words" =
  let c = ctx () and d = deck () in
  let has lang words =
    let h = Option.get (quiz_html c ~lang ~title:"Fritteuse" d) in
    List.for_all (fun w -> Lfm_base.Text.contains h w) words
  in
  has "de-DE" [ "Fritteuse: Quiz"; "Datum"; "Lösung"; "B</td>" ]
  && has "fr" [ "Nom"; "Corrigé" ]
  && has "es" [ "Cuestionario"; "Fecha" ]
  && has "nl" [ "Answer key"; "Name" ]

let%test "a body that holds too much runs out of its box in the print, inside the slide" =
  let c = ctx () and d = deck () in
  let input =
    { Lfm_native.Style.html = slides_html c ~lang:"en" ~title:"x" d; base; sheets = [] }
  in
  match Lfm_native.Style.compute ~print:(1280, 720) ~props:[] [ ((), input) ] with
  | Ok [ (_, Ok doc) ] ->
      let bottom = (c.design.body_box.y +. c.design.body_box.h) *. 4. /. 3. in
      let below slide =
        Array.exists
          (fun (t : Lfm_native.Style.text) ->
            Array.exists
              (fun (r : Lfm_native.Style.run) ->
                let y = r.y -. float_of_int ((slide - 1) * 720) in
                y > bottom && y +. r.h < 720.)
              t.runs)
          (Lfm_native.Style.texts doc ~variant:0)
      in
      below 2 && not (below 3)
  | _ -> false

let%test
    "every print has its pages on its paper, nothing shrunk; the shots are JPEGs [budget 2000ms: \
     five PDFs written by Krilla and proven by hayro, two with page images]" =
  let c = ctx () and d = deck () in
  match
    make c ~dir:(Sys.getcwd ()) ~lang:"en" ~title:"Fryer Safety" ~author:"Fox"
      ~papers:[ Paper.a4; Paper.letter ] d
  with
  | Error _ -> false
  | Ok t ->
      let jpeg s = String.length s > 2 && String.sub s 0 2 = "\xFF\xD8" in
      problems t ~slides:3 = []
      && t.slides.pages = 3
      && (t.slides.width, t.slides.height) = (960., 540.)
      && List.map (fun ((p : Paper.t), (n : pdf)) -> (p.key, n.pages, Float.round n.width)) t.notes
         = [ ("a4", 3, 595.); ("letter", 3, 612.) ]
      && List.for_all (fun (_, (n : pdf)) -> Float.abs (n.scale -. 1.) < 0.002) t.notes
      && List.map (fun ((p : Paper.t), (q : pdf)) -> (p.key, q.pages)) t.quiz
         = [ ("a4", 2); ("letter", 2) ]
      && t.attendance = [] && jpeg t.slide_shot && jpeg t.notes_shot
      && problems { t with slides = { t.slides with pages = 2 } } ~slides:3
         = [ "The slides print has 2 pages for its 3 slides." ]

let%fixture sheet_deck ?(attendance = true) papers =
  {
    dir = Sys.getcwd ();
    lang = "de";
    title = "Fritteuse";
    author = "";
    papers;
    attendance;
    shown = deck ();
  }

let%fixture rows html =
  List.length (String.split_on_char '<' html |> List.filter (fun p -> p = "tr>")) - 1

let%test "the attendance sheet: heading, lines, every slide title but the cover's, rows to fill" =
  let c = ctx () and d = deck () in
  let h = attendance_html c Paper.a4 ~lang:"de" ~title:"Fritteuse" d in
  let has sub = Lfm_base.Text.contains h sub in
  topics d = [ "Every morning"; "A fat fire starts. What do you reach for?" ]
  && has "Fritteuse: Unterweisungsnachweis"
  && has "Datum" && has "Unterweisende Person" && has "<span>Ort</span>" && has "<h2>Inhalte</h2>"
  && has "<li>Every morning</li>"
  && (not (has "<li>Fryer Safety</li>"))
  && has "<th>Name</th><th>Unterschrift</th>"
  && rows h >= 15
  && rows (attendance_html c Paper.letter ~lang:"en" ~title:"x" d) < rows h
  && Lfm_base.Text.contains
       (attendance_html c Paper.a4 ~lang:"fr" ~title:"x" d)
       "Feuille d'émargement"
  && Lfm_base.Text.contains (attendance_html c Paper.a4 ~lang:"es" ~title:"x" d) "Firma"

let%fixture long () =
  List.hd (deck ())
  :: List.init 40 (fun i ->
      {
        (List.nth (deck ()) 1) with
        Slide.n = i + 2;
        title = [ M.run (Printf.sprintf "Topic number %d of the briefing" i) ];
      })

let%test "topics that leave fewer than 15 rows send the table to a page of its own, header first" =
  let c = ctx () in
  let h = attendance_html c Paper.a4 ~lang:"en" ~title:"Long" (long ()) in
  let after = Option.get (Lfm_base.Text.find h "</section><section>") in
  rows h >= 15
  && Option.get (Lfm_base.Text.find h "<table") > after
  && Lfm_base.Text.contains h "<li>Topic number 39 of the briefing</li>"

let%test "only a deck that asks for it prints the attendance sheet" =
  let c = ctx () in
  let n d = List.length (List.filter (function Attendance _ -> true | _ -> false) (jobs c d)) in
  n (sheet_deck [ Paper.a4; Paper.letter ]) = 2
  && n (sheet_deck ~attendance:false [ Paper.a4; Paper.letter ]) = 0

let%test
    "the attendance sheet prints on each paper, one page filled to the foot [budget 500ms: five \
     PDFs written by Krilla and proven by hayro]" =
  let c = ctx () in
  let d = sheet_deck [ Paper.a4; Paper.letter ] in
  let printed =
    List.map
      (fun j ->
        match run c d ~first:false j with
        | Ok (Attendance_pdf (p, pdf)) -> Some (p, pdf)
        | _ -> None)
      (List.filter (function Attendance _ -> true | _ -> false) (jobs c d))
  in
  (* Two more rows run onto a second page: the rows fill the page to within a row and the margin
     the estimate keeps. *)
  let over (paper : Paper.t) =
    let h = attendance_html c paper ~lang:"de" ~title:"Fritteuse" d.shown in
    let extra = String.concat "" (List.init 2 (fun _ -> "<tr><td></td><td></td></tr>")) in
    let h = Lfm_base.Text.replace_all h ~sub:"</tbody>" ~by:(extra ^ "</tbody>") in
    match sheet c d ~what:"x" paper h with Ok p -> p.pages | Error _ -> 0
  in
  match printed with
  | [ Some (a4, pa); Some (letter, pl) ] ->
      let t =
        {
          slides = pa;
          notes = [];
          quiz = [];
          attendance = [ (a4, pa); (letter, pl) ];
          slide_shot = "";
          notes_shot = "";
        }
      in
      problems { t with slides = { pa with pages = 0; width = 960.; height = 540. } } ~slides:0 = []
      && a4.key = "a4" && letter.key = "letter" && pa.pages = 1 && pl.pages = 1
      && Float.round pa.width = 595.
      && Float.round pl.width = 612.
      && Lfm_base.Text.contains pa.bytes "%PDF"
      && over Paper.a4 = 2
      && over Paper.letter = 2
      && (match
            sheet c d ~what:"x" Paper.a4
              (attendance_html c Paper.a4 ~lang:"en" ~title:"Long" (long ()))
          with
        | Ok p -> p.pages = 2
        | Error _ -> false)
      && problems
           {
             t with
             slides = { pa with pages = 0; width = 960.; height = 540. };
             attendance = [ (letter, pa) ];
           }
           ~slides:0
         = [ "The attendance print is 210 × 297 mm, not US Letter." ]
  | _ -> false

let%test "prints show the finished look; only the preview marks the fields" =
  let c = ctx () and d = deck () in
  let has s sub = Lfm_base.Text.contains s sub in
  (not (has (slides_html c ~lang:"en" ~title:"T" d) "#FFFF00"))
  && has (preview c ~lang:"en" ~title:"T" d) ".fill{background:#FFFF00"
