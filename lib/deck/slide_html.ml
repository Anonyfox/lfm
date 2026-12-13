module M = Lfm_lang.Markdown
module T = Lfm_office.Theme
module S = Lfm_office.Sfnt
module D = Design

type ctx = {
  design : D.t;
  fonts : Lfm_office.Fonts.t;
  pictures : (string, Lfm_office.Images.picture) Hashtbl.t;
}

type part = Title | Sub | Body | Left | Right | Statement | Notes of Lfm_office.Paper.t
type mark = { slide : int; part : part; size : float; line : float; box : D.box }

let part_name = function
  | Title -> "the title"
  | Sub -> "the subtitle"
  | Body -> "the body"
  | Left -> "the left column"
  | Right -> "the right column"
  | Statement -> "the statement"
  | Notes _ -> "the speaker notes"

let esc s =
  let b = Buffer.create (String.length s + 8) in
  String.iter
    (function
      | '<' -> Buffer.add_string b "&lt;"
      | '>' -> Buffer.add_string b "&gt;"
      | '&' -> Buffer.add_string b "&amp;"
      | '"' -> Buffer.add_string b "&#34;"
      | c -> Buffer.add_char b c)
    s;
  Buffer.contents b

let css_string s =
  let b = Buffer.create (String.length s + 2) in
  Buffer.add_char b '"';
  String.iter
    (function
      | ('"' | '\\') as c ->
          Buffer.add_char b '\\';
          Buffer.add_char b c
      | '\n' -> Buffer.add_string b "\\a "
      | c -> Buffer.add_char b c)
    s;
  Buffer.add_char b '"';
  Buffer.contents b

(* ── Faces ── *)

(* Each family once, its faces by slot: prints are compared by their HTML. Inline, so the HTML is
   the whole print. *)
let faces c =
  let b = Buffer.create 4096 in
  List.iter
    (fun family ->
      let fs =
        List.sort
          (fun (a : Lfm_office.Fonts.face) (b : Lfm_office.Fonts.face) ->
            compare (S.slot_name a.face.slot) (S.slot_name b.face.slot))
          (Lfm_office.Fonts.of_family c.fonts family)
      in
      List.iter
        (fun (f : Lfm_office.Fonts.face) ->
          let mime =
            if Filename.check_suffix (String.lowercase_ascii f.file) ".otf" then "font/otf"
            else "font/ttf"
          in
          Printf.bprintf b
            "@font-face{font-family:%s;src:url(data:%s;base64,%s);font-weight:%d;font-style:%s}"
            (css_string family) mime (Lfm_base.Base64.encode f.bytes) f.face.weight
            (if f.face.italic then "italic" else "normal"))
        fs)
    (T.families c.design.theme);
  Buffer.contents b

(* ── Style ── *)

let fill tokens style =
  let b = Buffer.create (String.length style * 2) in
  let n = String.length style in
  let ident ch = (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9') in
  let rec go i =
    if i < n then
      if style.[i] = '$' then (
        let j = ref (i + 1) in
        while !j < n && ident style.[!j] do
          incr j
        done;
        let name = String.sub style (i + 1) (!j - i - 1) in
        (match List.assoc_opt name tokens with
        | Some v -> Buffer.add_string b v
        | None -> Buffer.add_string b (String.sub style i (!j - i)));
        go !j)
      else (
        Buffer.add_char b style.[i];
        go (i + 1))
  in
  go 0;
  Buffer.contents b

(* Go's slide CSS (survey 5.1) with the fit's lines: text at the design's line, titles at its
   heading line, so what the print shows is what the check measured. Every text box is a flex
   column whose blocks never shrink, and nothing but the slide clips: text a box cannot hold runs
   out of it in the print as it spills in PowerPoint. *)
let slide_css =
  {|.slide{position:relative;width:960pt;height:540pt;overflow:hidden;background:#fff;color:$ink;font-family:$text,serif;font-kerning:normal;font-variant-ligatures:common-ligatures;break-after:page;margin:0}
.slide *{box-sizing:border-box}
.slide.cover{background:$accent;color:#fff}
.slide.section{background:$tint}
.tb{position:absolute;padding:$pad;display:flex;flex-direction:column}
.tb>*{flex:none}
.tb.b{justify-content:flex-end}.tb.ctr{justify-content:center}
.tb p{margin:0;line-height:$line}
.ttl p{font-family:$heading,serif;font-weight:$weight;color:$headcolor;line-height:$headline}
.cover .ttl p{color:#fff}
.cover .sub p{color:rgba(255,255,255,.85)}
.section .sub p{color:$muted}
.sh{font-family:$heading,serif;font-weight:700;color:$headcolor}
.bu{display:inline-block;color:$accent}
.qz{font-family:$heading,serif}
.ck{display:inline-block;width:.62em;height:.62em;border:.07em solid currentColor;vertical-align:-.04em}
.ck.done{background:currentColor}
a{color:inherit}
.bar{position:absolute;background:$accent}
.cover .bar{background:#fff}
.num{position:absolute;text-align:right;font-size:$number;color:$muted;display:flex;align-items:center;justify-content:flex-end}
.stmt p{font-style:italic;color:$accent}
.note{margin:0;background:$tint;border-left:4.5pt solid $accent;padding:$pad $pad $pad 5.7pt}
.tb table{border-collapse:collapse;table-layout:fixed;width:100%}
.tb td{vertical-align:top;line-height:$line}
.tb td.h{font-family:$heading,serif;font-weight:700}
.slide img.pic{position:absolute;display:block}
.tb img{display:block}
.notes{position:absolute;font-size:$notes;line-height:1.45;color:$ink}
.notes p{margin:0 0 4pt}
|}

let style (d : D.t) =
  let t = d.theme in
  let pt v = Printf.sprintf "%.2fpt" v in
  fill
    [
      ("text", css_string t.text);
      ("heading", css_string t.heading);
      ("ink", t.ink);
      ("muted", t.muted);
      ("accent", t.accent);
      ("tint", t.tint);
      ("headcolor", if t.heading_accent then t.accent else t.ink);
      ("weight", if t.heading_bold then "700" else "400");
      ("pad", pt d.pad);
      ("number", pt d.number);
      ("notes", pt d.notes);
      ("line", Printf.sprintf "%.4f" d.line);
      ("headline", Printf.sprintf "%.4f" d.head_line);
    ]
    slide_css

(* ── Text ── *)

let pt v = Printf.sprintf "%.2fpt" v

let at (x : D.box) =
  Printf.sprintf "left:%s;top:%s;width:%s;height:%s" (pt x.x) (pt x.y) (pt x.w) (pt x.h)

(* A list item's number as PowerPoint's levels write it: 1, a, i. *)
let ordinal n level =
  match level with
  | 1 -> String.make 1 (Char.chr (Char.code 'a' + ((n - 1) mod 26)))
  | 2 when n <= 12 ->
      [| "i"; "ii"; "iii"; "iv"; "v"; "vi"; "vii"; "viii"; "ix"; "x"; "xi"; "xii" |].(n - 1)
  | _ -> string_of_int n

(* The first mark the text face draws, else the last one listed. *)
let glyph c marks =
  let covered m =
    match Lfm_office.Fonts.regular c.fonts c.design.theme.text with
    | Some f -> S.covers f (Uchar.utf_decode_uchar (String.get_utf_8_uchar m 0))
    | None -> false
  in
  match List.find_opt covered marks with
  | Some m -> m
  | None -> List.nth marks (List.length marks - 1)

let rec text ?quiz c b ~size (bs : M.block list) =
  let d = c.design in
  let first = ref true in
  let gap v =
    if !first then (
      first := false;
      "0")
    else pt v
  in
  let bullets = [| glyph c [ "•"; "-" ]; glyph c [ "–"; "-" ]; glyph c [ "◦"; "·"; "-" ] |] in
  List.iter
    (fun (bl : M.block) ->
      match bl.kind with
      | Para rs ->
          Printf.bprintf b {|<p style="margin-top:%s">|} (gap (size *. 0.5));
          M.html b rs;
          Buffer.add_string b "</p>"
      | Heading (_, rs) | Title rs | Subtitle rs ->
          Printf.bprintf b {|<p class="sh" style="margin-top:%s">|} (gap (size *. 0.5));
          M.html b rs;
          Buffer.add_string b "</p>"
      | List { ordered; items } ->
          let counters = Array.make 3 0 in
          let is_quiz = match quiz with Some (q : M.block) -> q.line = bl.line | None -> false in
          let ind = D.indent size in
          List.iteri
            (fun j (it : M.item) ->
              let l = max 0 (min 2 it.level) in
              counters.(l) <- counters.(l) + 1;
              for k = l + 1 to 2 do
                counters.(k) <- 0
              done;
              let mark =
                if is_quiz then
                  Printf.sprintf {|<span class="qz">%c.</span>|} (Char.chr (Char.code 'A' + j))
                else if it.check then
                  if it.checked then {|<span class="ck done"></span>|}
                  else {|<span class="ck"></span>|}
                else if ordered then esc (ordinal counters.(l) l ^ ".")
                else esc bullets.(l)
              in
              Printf.bprintf b
                {|<p style="margin-top:%s;padding-left:%s"><span class="bu" style="margin-left:-%s;width:%s">%s</span>|}
                (gap (if j = 0 then size *. 0.5 else size *. 0.3))
                (pt (ind *. float_of_int (l + 1)))
                (pt ind) (pt ind) mark;
              M.html b it.inlines;
              Buffer.add_string b "</p>")
            items
      | Box children ->
          Printf.bprintf b {|<blockquote class="note" style="margin-top:%s">|} (gap (size *. 0.5));
          text ?quiz c b ~size children;
          Buffer.add_string b "</blockquote>"
      | Table t ->
          Printf.bprintf b {|<table style="margin-top:%s;font-size:%s">|}
            (gap (size *. 0.5))
            (pt d.table);
          table c b t
      | Image fig -> (
          match Hashtbl.find_opt c.pictures fig.src with
          | Some p when p.px > 0 && p.py > 0 ->
              (* As wide as the box's text, at its aspect: what does not fit shows running off. *)
              Printf.bprintf b
                {|<img src="%s" alt="%s" style="margin-top:%s;width:100%%;aspect-ratio:%d/%d">|}
                (data_url p) (esc fig.alt)
                (gap (size *. 0.5))
                p.px p.py
          | _ -> ())
      | Columns _ | Form _ | Signature _ | Page_break | Ornament ->
          (* No place on a slide: the checks name them. *)
          ())
    bs

and data_url (p : Lfm_office.Images.picture) =
  Printf.sprintf "data:image/%s;base64,%s"
    (if p.ext = "jpg" then "jpeg" else p.ext)
    (Lfm_base.Base64.encode p.bytes)

(* A table as the .pptx's cells and rules: the head in the heading face, bold; a first cell in bold
   starts a total row. *)
and table c b (t : M.table) =
  let d = c.design and th = c.design.theme in
  let ws = M.widths t in
  let al =
    Array.of_list
      (List.map (function M.Left -> "left" | Center -> "center" | Right -> "right") (M.aligns t))
  in
  let align i = if Array.length al = 0 then "left" else al.(min i (Array.length al - 1)) in
  let line w color = if w = 0. then "none" else Printf.sprintf "%.2fpt solid %s" w color in
  Buffer.add_string b "<colgroup>";
  List.iter (fun w -> Printf.bprintf b {|<col style="width:%.2f%%">|} (w *. 100.)) ws;
  Buffer.add_string b "</colgroup>";
  let rows = t.head :: t.rows in
  let n = List.length rows and ncols = List.length ws in
  List.iteri
    (fun ri row ->
      let head = ri = 0 and last = ri = n - 1 in
      let total = (not head) && match row with (r :: _) :: _ -> r.M.bold | _ -> false in
      Buffer.add_string b "<tr>";
      for i = 0 to ncols - 1 do
        let top, bottom, side, top_c, bottom_c, bg =
          match th.table with
          | "booktabs" ->
              ( (if head then 1. else 0.),
                (if head then 0.75 else if last then 1. else 0.),
                0.,
                th.ink,
                th.ink,
                "" )
          | "grid" ->
              ( 0.5,
                0.5,
                0.5,
                th.stroke,
                th.stroke,
                if head then "background:" ^ th.tint ^ ";" else "" )
          | _ ->
              ( 0.,
                (if head then 0.75 else 0.5),
                0.,
                th.ink,
                (if head then th.ink else th.stroke),
                "" )
        in
        let top, top_c = if total then (0.75, th.ink) else (top, top_c) in
        Printf.bprintf b
          {|<td%s style="%spadding:%s %s;text-align:%s;border-top:%s;border-bottom:%s;border-left:%s;border-right:%s">|}
          (if head then {| class="h"|} else "")
          bg
          (pt (d.pad *. 0.6))
          (pt d.pad) (align i) (line top top_c) (line bottom bottom_c) (line side th.stroke)
          (line side th.stroke);
        (match List.nth_opt row i with Some cell -> M.html b cell | None -> ());
        Buffer.add_string b "</td>"
      done;
      Buffer.add_string b "</tr>")
    rows;
  Buffer.add_string b "</table>"

(* The elements [text] writes for a block, each a child of its box: what {!Fit} reads back. *)
let pieces c (bl : M.block) =
  match bl.kind with
  | Para _ | Heading _ | Title _ | Subtitle _ | Box _ | Table _ -> 1
  | List { items; _ } -> List.length items
  | Image fig -> (
      match Hashtbl.find_opt c.pictures fig.src with
      | Some (p : Lfm_office.Images.picture) when p.px > 0 && p.py > 0 -> 1
      | _ -> 0)
  | Columns _ | Form _ | Signature _ | Page_break | Ornament -> 0

(* ── Slides ── *)

let slide ?(mark = ignore) c b (s : Slide.t) =
  let d = c.design in
  let box ?(cls = "") ?(anchor = "") part (x : D.box) size line body =
    mark { slide = s.n; part; size; line; box = x };
    Printf.bprintf b {|<div class="tb%s%s" style="%s;font-size:%s" data-fit="%d">|}
      (if cls = "" then "" else " " ^ cls)
      (if anchor = "" then "" else " " ^ anchor)
      (at x) (pt size) s.n;
    body ();
    Buffer.add_string b "</div>"
  in
  let para rs () =
    Buffer.add_string b "<p>";
    M.html b rs;
    Buffer.add_string b "</p>"
  in
  let bar x = Printf.bprintf b {|<div class="bar" style="%s"></div>|} (at x) in
  Printf.bprintf b {|<section class="slide %s">|} (Slide.layout_key s.layout);
  (match s.layout with
  | Cover ->
      bar d.cover_bar;
      box ~cls:"ttl" ~anchor:"b" Title d.cover_title d.cover d.head_line (para s.title);
      if s.sub <> [] then box ~cls:"sub" Sub d.cover_sub d.sub d.line (para s.sub)
  | Section ->
      bar d.section_bar;
      box ~cls:"ttl" ~anchor:"b" Title d.section_title d.section d.head_line (para s.title);
      if s.sub <> [] then box ~cls:"sub" Sub d.section_sub d.sub d.line (para s.sub)
  | Content | Two | Picture | Statement ->
      bar d.bar;
      box ~cls:"ttl" ~anchor:"b" Title d.title_box d.head d.head_line (para s.title);
      let blocks ?quiz size bs () = text ?quiz c b ~size bs in
      (match s.layout with
      | Two ->
          let cols =
            List.find_map
              (fun (bl : M.block) ->
                match bl.kind with Columns { cols; _ } -> Some cols | _ -> None)
              s.body
            |> Option.value ~default:[]
          in
          List.iteri
            (fun i col ->
              if i < 2 then
                let part, x = if i = 0 then (Left, d.left) else (Right, d.right) in
                box part x d.body d.line (blocks d.body col))
            cols
      | Picture -> (
          let fig =
            List.find_map
              (fun (bl : M.block) -> match bl.kind with Image f -> Some f | _ -> None)
              s.body
          in
          match fig with
          | Some fig -> (
              match Hashtbl.find_opt c.pictures fig.src with
              | Some p when p.px > 0 && p.py > 0 ->
                  Printf.bprintf b {|<img class="pic" src="%s" alt="%s" style="%s">|} (data_url p)
                    (esc fig.alt)
                    (at (D.picture d ~px:p.px ~py:p.py))
              | _ -> ())
          | None -> ())
      | Statement ->
          let inner =
            List.concat_map
              (fun (bl : M.block) -> match bl.kind with Box ch -> ch | _ -> [ bl ])
              s.body
          in
          box ~cls:"stmt" ~anchor:"ctr" Statement d.statement d.quote d.line (blocks d.quote inner)
      | _ -> box Body d.body_box d.body d.line (blocks ?quiz:s.quiz d.body s.body));
      Printf.bprintf b {|<div class="num" style="%s">%d</div>|} (at d.number_box) s.n);
  Buffer.add_string b "</section>"

(* ── Notes ── *)

let notes ?(mark = ignore) c b paper ~answer (s : Slide.t) =
  let d = c.design in
  let page = D.notes_page paper in
  mark { slide = s.n; part = Notes paper; size = d.notes; line = 1.45; box = page.text };
  Printf.bprintf b {|<div class="notes" style="%s" data-fit="%d">|} (at page.text) s.n;
  text c b ~size:d.notes s.notes;
  (match s.quiz with
  | Some q ->
      Printf.bprintf b {|<p style="margin-top:6pt"><strong>%s: %s</strong></p>|} (esc answer)
        (esc (Slide.answer q))
  | None -> ());
  Buffer.add_string b "</div>"

let document ~lang ~title ~css c body =
  Printf.sprintf
    {|<!doctype html><html lang="%s"><head><meta charset="utf-8"><title>%s</title><style>%s%s%s</style></head><body>%s</body></html>|}
    (esc lang) (esc title) (faces c) (style c.design) css body

type words = {
  quiz : string;
  name : string;
  date : string;
  key : string;
  answer : string;
  attendance : string;
  trainer : string;
  place : string;
  topics : string;
  signature : string;
}

let words lang =
  let base = String.lowercase_ascii (List.hd (String.split_on_char '-' lang)) in
  match base with
  | "de" ->
      {
        quiz = "Quiz";
        name = "Name";
        date = "Datum";
        key = "Lösung";
        answer = "Antwort";
        attendance = "Unterweisungsnachweis";
        trainer = "Unterweisende Person";
        place = "Ort";
        topics = "Inhalte";
        signature = "Unterschrift";
      }
  | "fr" ->
      {
        quiz = "Quiz";
        name = "Nom";
        date = "Date";
        key = "Corrigé";
        answer = "Réponse";
        attendance = "Feuille d'émargement";
        trainer = "Formateur";
        place = "Lieu";
        topics = "Thèmes abordés";
        signature = "Signature";
      }
  | "es" ->
      {
        quiz = "Cuestionario";
        name = "Nombre";
        date = "Fecha";
        key = "Soluciones";
        answer = "Respuesta";
        attendance = "Registro de asistencia";
        trainer = "Formador";
        place = "Lugar";
        topics = "Contenidos";
        signature = "Firma";
      }
  | _ ->
      {
        quiz = "Quiz";
        name = "Name";
        date = "Date";
        key = "Answer key";
        answer = "Answer";
        attendance = "Attendance";
        trainer = "Trainer";
        place = "Place";
        topics = "Topics";
        signature = "Signature";
      }
