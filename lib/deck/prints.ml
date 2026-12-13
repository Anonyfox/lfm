module M = Lfm_lang.Markdown
module H = Slide_html
module P = Lfm_native.Print
module Paper = Lfm_office.Paper

type pdf = { bytes : string; pages : int; width : float; height : float; scale : float }

type t = {
  slides : pdf;
  notes : (Paper.t * pdf) list;
  quiz : (Paper.t * pdf) list;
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

let preview (c : H.ctx) ~lang ~title slides =
  let answer = (H.words lang).answer in
  let b = Buffer.create 65536 in
  Printf.bprintf b {|<h1>%s</h1>|} (esc title);
  List.iter
    (fun (s : Slide.t) ->
      Buffer.add_string b {|<div class="deck"><div class="frame">|};
      H.slide c b s;
      Buffer.add_string b {|</div><div class="pnotes">|};
      H.text c b ~size:11. s.notes;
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

let fixed ?preview_scale ~lang ~title ~author ~size ~previews html =
  let paper = paper_of size in
  let* out =
    P.pdf ?preview_scale ~files:[] ~paper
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
  shown : Slide.t list;
}

(* One print of one deck: what [make_all] spreads over the cores, every deck's at once. *)
type job = Slides | Notes of Paper.t | Quiz of Paper.t * string

type made =
  | Slides_pdf of pdf * (int * string) list
  | Notes_pdf of Paper.t * pdf * (int * string) list
  | Quiz_pdf of Paper.t * pdf

let jobs c (d : deck) =
  (Slides :: List.map (fun p -> Notes p) d.papers)
  @
  match quiz_html c ~lang:d.lang ~title:d.title d.shown with
  | None -> []
  | Some html -> List.map (fun p -> Quiz (p, html)) d.papers

let run c (d : deck) ~first job =
  match job with
  | Slides ->
      let* pdf, sp =
        fixed ~preview_scale:1.5 ~lang:d.lang ~title:d.title ~author:d.author
          ~size:(Design.width, Design.height) ~previews:[ 0 ]
          (slides_html c ~lang:d.lang ~title:d.title d.shown)
      in
      Ok (Slides_pdf (pdf, sp))
  | Notes paper ->
      let page = Design.notes_page paper in
      let* pdf, previews =
        fixed ~lang:d.lang
          ~title:(d.title ^ " - Notes (" ^ paper.label ^ ")")
          ~author:d.author ~size:(page.page_w, page.page_h)
          ~previews:(if first then [ 0 ] else [])
          (notes_html c paper ~lang:d.lang ~title:d.title d.shown)
      in
      Ok (Notes_pdf (paper, pdf, previews))
  | Quiz (paper, html) ->
      let w = pt_of_mm paper.width_mm and h = pt_of_mm paper.height_mm in
      let* (book : P.book) =
        P.book ~html ~base:d.dir ~lang:d.lang
          ~title:(d.title ^ " - Quiz (" ^ paper.label ^ ")")
          ~author:d.author ~size:(w, h)
          ~margins:
            {
              top = pt_of_mm 20.;
              bottom = pt_of_mm 22.;
              inner = pt_of_mm 20.;
              outer = pt_of_mm 20.;
            }
          ~profile:`Screen ~numbers:false ()
      in
      Ok
        (Quiz_pdf
           (paper, { bytes = book.pdf; pages = book.pages; width = w; height = h; scale = 1. }))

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

let make c ~dir ~lang ~title ~author ~papers slides =
  match make_all c [ ((), { dir; lang; title; author; papers; shown = slides }) ] with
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
  { H.design = Design.make theme ~text:face ~heading:face; fonts; pictures = Hashtbl.create 1 }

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
                let y = r.y -. (float_of_int (slide - 1) *. 720.) in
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
      && jpeg t.slide_shot && jpeg t.notes_shot
      && problems { t with slides = { t.slides with pages = 2 } } ~slides:3
         = [ "The slides print has 2 pages for its 3 slides." ]

let%test "prints show the finished look; only the preview marks the fields" =
  let c = ctx () and d = deck () in
  let has s sub = Lfm_base.Text.contains s sub in
  (not (has (slides_html c ~lang:"en" ~title:"T" d) "#FFFF00"))
  && has (preview c ~lang:"en" ~title:"T" d) ".fill{background:#FFFF00"
