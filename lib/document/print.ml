module M = Lfm_lang.Markdown
module T = Lfm_office.Theme
module S = Lfm_office.Sfnt

(* The space between layout columns, as the .docx's cell margin. *)
let gutter = 8.

(* A box's cell margins and rule, taken from the width its content gets in the .docx. *)
let box_inset = 10.5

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

(* Every face of the text and heading families, each family once, slots in a stable order: prints
   are compared by their HTML. Inline, so the HTML is the whole print and the paginator needs
   nothing from the folder. *)
let font_faces (fonts : Lfm_office.Fonts.t) (theme : T.t) =
  let b = Buffer.create 4096 in
  List.iter
    (fun family ->
      let faces =
        List.sort
          (fun (a : Lfm_office.Fonts.face) (b : Lfm_office.Fonts.face) ->
            compare (S.slot_name a.face.slot) (S.slot_name b.face.slot))
          (Lfm_office.Fonts.of_family fonts family)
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
        faces)
    (T.families theme);
  Buffer.contents b

(* The first mark the text face draws, else the last one listed. *)
let glyph face marks =
  let covered m =
    match face with
    | Some f -> S.covers f (String.get_utf_8_uchar m 0 |> Uchar.utf_decode_uchar)
    | None -> false
  in
  match List.find_opt covered marks with
  | Some m -> m
  | None -> List.nth marks (List.length marks - 1)

(* ── Style ── *)

(* The .docx's styles as CSS, $tokens filled from the metrics. *)
let doc_style =
  {|*{box-sizing:border-box}
body{font-kerning:normal;font-variant-ligatures:common-ligatures}
section{margin:0;padding:0}
p{margin:0;padding:0 0 $after;orphans:2;widows:2}
p.indent{text-indent:$indent}
.title{font-family:$heading;font-size:$title;line-height:$headlh;color:$titlecolor;font-weight:$weight;padding-bottom:$u3}
.subtitle{font-size:$h2;line-height:$headlh;color:$muted;padding-bottom:$u6}
h1,h2,h3{font-family:$heading;color:$headcolor;font-weight:$weight;line-height:$headlh;margin:0}
h1{font-size:$h1;padding:$u6 0 $u2}
h2{font-size:$h2;padding:$u5 0 $u15}
h3{font-size:$h3;font-style:$slant;padding:$u4 0 $u1}
.center{text-align:center}
$fill
a{color:$accent}
.list{padding:0 0 $u1}
.item{display:flex;break-inside:avoid}
.item .mark{flex:0 0 5mm;color:$accent}
.item .mark.plain{color:inherit}
.item .mark.check::before{content:"";display:inline-block;width:.6em;height:.6em;border:.07em solid currentColor;vertical-align:-.03em}
.item .mark.check.done::before{background:currentColor}
.box{border-left:2.25pt solid $accent;background:$tint;padding:$u1 3.5mm;margin:0 0 $spacer;break-inside:avoid}
.box p.quote{padding:0 0 $u1}
table{border-collapse:collapse;width:100%;table-layout:fixed;margin-bottom:$spacer}
tr{break-inside:avoid}
thead{display:table-header-group}
h1,h2,h3,.title,.subtitle{break-after:avoid}
td,th{padding:$u1 1.5mm;vertical-align:top;text-align:left;font-weight:400}td.fig{font-variant-numeric:tabular-nums}
th{font-family:$heading;font-weight:700;font-size:$label}
.t-booktabs{border-top:1pt solid $ink;border-bottom:1pt solid $ink}
.t-booktabs th,.t-hairline th{border-bottom:.75pt solid $ink}
.t-hairline td{border-bottom:.5pt solid $rule}
.t-grid td,.t-grid th{border:.5pt solid $rule}
.t-grid th{background:$tint}
tr.total td{border-top:.75pt solid $ink}
.layout td{padding:0;border:0}
.columns td:not(:last-child){padding-right:$gutter}
.form td{padding:$u2 0 $u05}
.form td.label{color:$muted;font-size:$label;vertical-align:bottom}
.form td.value{border-bottom:.5pt solid $muted;vertical-align:bottom}
.sign td{padding:0;vertical-align:top}
.sign .line{height:$u10;border-bottom:.5pt solid $ink}
.sign .who{color:$muted;font-size:$label;padding-top:$u1}
.ornament{text-align:center;color:$accent;padding:$u3 0}
.ornament.rule::after{content:"";display:inline-block;width:24mm;border-bottom:.75pt solid $accent}
img{display:block;max-width:100%;margin:$u1 0 $u2}
html,body{margin:0;background:#fff;font:$base/$line $text,serif;color:$ink}
|}

let fill_tokens tokens style =
  let b = Buffer.create (String.length style * 2) in
  let n = String.length style in
  let ident c = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') in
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

let style (m : T.metrics) ~highlight =
  let t = m.theme in
  let pt v = Printf.sprintf "%.2fpt" v and mm v = Printf.sprintf "%.2fmm" v in
  let u k = pt (k *. m.unit) in
  fill_tokens
    [
      ("base", pt t.base);
      ("line", pt m.print_line);
      ("headlh", Printf.sprintf "%.3f" m.print_head_factor);
      ("text", css_string t.text);
      ("heading", css_string t.heading);
      ("ink", t.ink);
      ("muted", t.muted);
      ("accent", t.accent);
      ("tint", t.tint);
      ("rule", t.stroke);
      ("headcolor", if t.heading_accent then t.accent else t.ink);
      ("titlecolor", if t.heading_accent || t.accent <> t.ink then t.accent else t.ink);
      ("weight", if t.heading_bold then "700" else "400");
      (* A third-level heading without bold stands apart in italic, as in the .docx. *)
      ("slant", if t.heading_bold then "normal" else "italic");
      ("gutter", mm gutter);
      ("label", pt (m.small +. 0.5));
      ("after", pt (if t.indent then 0. else 2. *. m.unit));
      ("indent", pt (t.base *. 1.2));
      ("title", pt m.title);
      ("h1", pt m.h1);
      ("h2", pt m.h2);
      ("h3", pt m.h3);
      (* The paragraph Word needs after a table, exactly 6 pt in every app. *)
      ("spacer", pt 6.);
      ("u05", u 0.5);
      ("u1", u 1.);
      ("u15", u 1.5);
      ("u2", u 2.);
      ("u3", u 3.);
      ("u4", u 4.);
      ("u5", u 5.);
      ("u6", u 6.);
      ("u10", u 10.);
      ("fill", if highlight then ".fill{background:#FFFF00}" else "");
    ]
    doc_style

(* ── Blocks ── *)

(* A list item's number as Word's levels write it: 1, a, i. *)
let ordinal n level =
  match level with
  | 1 -> String.make 1 (Char.chr (Char.code 'a' + ((n - 1) mod 26)))
  | 2 when n <= 12 ->
      [| "i"; "ii"; "iii"; "iv"; "v"; "vi"; "vii"; "viii"; "ix"; "x"; "xi"; "xii" |].(n - 1)
  | _ -> string_of_int n

type ctx = {
  m : T.metrics;
  text_face : S.face option;
  pictures : (string, Lfm_office.Images.picture) Hashtbl.t;
}

let data_url (p : Lfm_office.Images.picture) =
  Printf.sprintf "data:image/%s;base64,%s"
    (if p.ext = "jpg" then "jpeg" else p.ext)
    (Lfm_base.Base64.encode p.bytes)

let rec blocks c b ~width (bs : M.block list) =
  let add fmt = Printf.bprintf b fmt in
  let runs rs = M.html b rs in
  let center (bl : M.block) = if bl.center then "center" else "" in
  ignore
    (List.fold_left
       (fun prev (bl : M.block) ->
         (match bl.kind with
         | Title rs | Subtitle rs ->
             let cls = match bl.kind with Title _ -> "title" | _ -> "subtitle" in
             add {|<p class="%s%s">|} cls (if bl.center then " center" else "");
             runs rs;
             add "</p>"
         | Heading (level, rs) ->
             add {|<h%d class="%s">|} level (center bl);
             runs rs;
             add "</h%d>" level
         | Para rs ->
             let indent = c.m.theme.indent && prev = `Para in
             let cls =
               String.concat " "
                 (List.filter (( <> ) "") [ center bl; (if indent then "indent" else "") ])
             in
             add {|<p class="%s">|} cls;
             runs rs;
             add "</p>"
         | List { ordered; items } ->
             add {|<div class="list">|};
             let counters = Array.make 3 0 in
             let marks =
               [|
                 glyph c.text_face [ "•"; "-" ];
                 glyph c.text_face [ "–"; "-" ];
                 glyph c.text_face [ "◦"; "·"; "-" ];
               |]
             in
             List.iter
               (fun (it : M.item) ->
                 let l = max 0 (min 2 it.level) in
                 counters.(l) <- counters.(l) + 1;
                 for k = l + 1 to 2 do
                   counters.(k) <- 0
                 done;
                 (* Check boxes are drawn, not glyphs: the print needs no face that has them. *)
                 let mark, cls =
                   if it.check then
                     ("", if it.checked then "mark plain check done" else "mark plain check")
                   else if ordered then (ordinal counters.(l) l ^ ".", "mark plain")
                   else (marks.(l), "mark")
                 in
                 add
                   {|<div class="item" style="padding-left:%dmm"><span class="%s">%s</span><span>|}
                   (5 * l) cls (esc mark);
                 runs it.inlines;
                 add "</span></div>")
               items;
             add "</div>"
         | Table t ->
             let al =
               Array.of_list
                 (List.map
                    (function M.Left -> "left" | Center -> "center" | Right -> "right")
                    (M.aligns t))
             in
             let align i =
               if Array.length al = 0 then "left" else al.(min i (Array.length al - 1))
             in
             add {|<table class="t-%s"><colgroup>|} c.m.theme.table;
             List.iter (fun w -> add {|<col style="width:%.1f%%">|} (w *. 100.)) (M.widths t);
             add "</colgroup><thead><tr>";
             List.iteri
               (fun i cell ->
                 add {|<th style="text-align:%s">|} (align i);
                 runs cell;
                 add "</th>")
               t.head;
             add "</tr></thead>";
             let ncols = List.length t.head in
             List.iter
               (fun row ->
                 let total =
                   match row with (r :: _) :: _ when r.M.bold -> {| class="total"|} | _ -> ""
                 in
                 add "<tr%s>" total;
                 for i = 0 to ncols - 1 do
                   add {|<td%s style="text-align:%s">|}
                     (if M.numeric t i then {| class="fig"|} else "")
                     (align i);
                   (match List.nth_opt row i with Some cell -> runs cell | None -> ());
                   add "</td>"
                 done;
                 add "</tr>")
               t.rows;
             add "</table>"
         | Image fig -> (
             match Hashtbl.find_opt c.pictures fig.src with
             | Some p when p.px > 0 && p.py > 0 ->
                 let w, _ = Lfm_office.Images.size_mm fig.size p ~width in
                 add {|<img src="%s" alt="%s" style="width:%.1fmm%s">|} (data_url p) (esc fig.alt) w
                   (if bl.center then ";margin-left:auto;margin-right:auto" else "")
             | _ -> ())
         | Page_break ->
             (* Pages break between the top-level sections; inside a container there is no page
                to start. *)
             ()
         | Ornament -> (
             let o = c.m.theme.ornament in
             let one =
               o <> ""
               &&
               let d = String.get_utf_8_uchar o 0 in
               Uchar.utf_decode_is_valid d && Uchar.utf_decode_length d = String.length o
             in
             match c.text_face with
             | Some f when one && S.covers f (Uchar.utf_decode_uchar (String.get_utf_8_uchar o 0))
               ->
                 add {|<div class="ornament">%s</div>|} (esc o)
             | _ -> add {|<div class="ornament rule"></div>|})
         | Box children ->
             (* Paragraphs and headings in a box are the .docx's Quote paragraphs. *)
             add {|<div class="box">|};
             List.iter
               (fun (ch : M.block) ->
                 match ch.kind with
                 | Para rs | Heading (_, rs) ->
                     add {|<p class="quote">|};
                     runs rs;
                     add "</p>"
                 | _ -> blocks c b ~width:(width -. box_inset) [ ch ])
               children;
             (match List.rev children with
             | [] | { kind = Table _ | Columns _; _ } :: _ -> add {|<p class="quote"><br></p>|}
             | _ -> ());
             add "</div>"
         | Columns { cols; widths } ->
             let total = List.fold_left ( +. ) 0. widths in
             let shares =
               List.map (fun w -> if total > 0. then w /. total else 0.) widths |> Array.of_list
             in
             add {|<table class="layout columns"><colgroup>|};
             Array.iter (fun s -> add {|<col style="width:%.1f%%">|} (s *. 100.)) shares;
             add "</colgroup><tr>";
             let last = List.length cols - 1 in
             List.iteri
               (fun i col ->
                 let share = if i < Array.length shares then shares.(i) else 0. in
                 (* The last column has no gutter at its right. *)
                 let inner = (width *. share) -. if i = last then 0. else gutter in
                 add "<td>";
                 blocks c b ~width:inner col;
                 add "</td>")
               cols;
             add "</tr></table>"
         | Form fields ->
             add {|<table class="layout form"><colgroup><col style="width:34%%"><col></colgroup>|};
             List.iter
               (fun (f : M.field) ->
                 add {|<tr><td class="label">|};
                 runs f.label;
                 add {|</td><td class="value">|};
                 runs f.value;
                 add "</td></tr>")
               fields;
             add "</table>"
         | Signature fields ->
             (* The signers share the width as in the .docx: one part each, 0.12 between. *)
             let n = float_of_int (List.length fields) in
             let part = 100. /. (n +. (0.12 *. (n -. 1.))) in
             add {|<table class="layout sign"><colgroup>|};
             List.iteri
               (fun i _ ->
                 if i > 0 then add {|<col style="width:%.2f%%">|} (part *. 0.12);
                 add {|<col style="width:%.2f%%">|} part)
               fields;
             add "</colgroup><tr>";
             List.iteri
               (fun i (f : M.field) ->
                 if i > 0 then add "<td></td>";
                 add {|<td><div class="line"></div><div class="who">|};
                 runs f.label;
                 add "</div></td>")
               fields;
             add "</tr></table>");
         match bl.kind with Para _ -> `Para | _ -> `Other)
       `None bs)

(* The blocks between page breaks: each a page or more. *)
let pages (bs : M.block list) =
  let rec go cur acc = function
    | [] -> List.rev (List.rev cur :: acc)
    | ({ M.kind = Page_break; _ } : M.block) :: rest -> go [] (List.rev cur :: acc) rest
    | b :: rest -> go (b :: cur) acc rest
  in
  go [] [] bs

let html ~(metrics : T.metrics) ~fonts ~pictures ?(highlight = false) (d : Source.t) =
  let b = Buffer.create 65536 in
  Printf.bprintf b
    {|<!doctype html><html lang="%s"><head><meta charset="utf-8"><title>%s</title><style>%s%s</style></head><body>|}
    (esc d.lang) (esc d.title) (font_faces fonts metrics.theme) (style metrics ~highlight);
  let c =
    { m = metrics; text_face = Lfm_office.Fonts.regular fonts metrics.theme.text; pictures }
  in
  List.iter
    (fun page ->
      Buffer.add_string b "<section>";
      blocks c b ~width:metrics.text_width page;
      Buffer.add_string b "</section>")
    (pages d.blocks);
  Buffer.add_string b "</body></html>";
  Buffer.contents b

(* ── The PDF ── *)

let pt mm = mm *. 72. /. 25.4

let rgb hex =
  let h = if String.length hex = 7 && hex.[0] = '#' then String.sub hex 1 6 else hex in
  let byte k = Option.value (int_of_string_opt ("0x" ^ String.sub h k 2)) ~default:0 in
  if String.length h = 6 then (byte 0, byte 2, byte 4) else (0, 0, 0)

let running (m : T.metrics) (d : Source.t) =
  (* The header's fields print as their text: no highlight, Markdown or ties, as in Word. *)
  let header = M.plain (M.fields [ M.run d.header ]) in
  let footer = Source.footer_text d in
  if header = "" && footer = "" then None
  else
    Some
      {
        Lfm_native.Print.header;
        footer;
        size = m.small;
        color = rgb m.theme.muted;
        distance = pt m.header;
        bare_first = d.cover;
      }

let print ~(metrics : T.metrics) ~fonts ~pictures ~dir ~product ~seller (d : Source.t) =
  let m = metrics in
  Lfm_native.Print.book ?running:(running m d)
    ~html:(html ~metrics ~fonts ~pictures d)
    ~base:dir ~lang:d.lang
    ~title:(if d.title = "" then product else d.title)
    ~author:seller
    ~size:(pt m.paper.width_mm, pt m.paper.height_mm)
      (* Half a millimetre less measure than Word: where a line ends within a point of the
         margin, Word wraps and the print would not. *)
    ~margins:
      { top = pt m.top; bottom = pt m.bottom; inner = pt m.margin; outer = pt (m.margin +. 0.5) }
    ~profile:`Screen ~numbers:false ()

let check (d : Source.t) ~paper:_ ~pages =
  if d.pages > 0 && pages <> d.pages then
    Some
      (Printf.sprintf "prints on %d page%s; its front matter plans %d." pages
         (if pages = 1 then "" else "s")
         d.pages)
  else None

(* ── Tests ── *)

let%fixture lora_faces () =
  List.map
    (fun name ->
      let bytes = Option.get (Lfm_base.Fs.read ("../book/data/fonts/" ^ name ^ ".bin")) in
      { Lfm_office.Fonts.file = name ^ ".ttf"; bytes; face = Result.get_ok (S.read bytes) })
    [ "Lora-Regular"; "Lora-Bold"; "Lora-Italic"; "Lora-BoldItalic" ]

let%fixture lora () = { Lfm_office.Fonts.faces = lora_faces (); licences = [] }

let%fixture metrics ?(fonts = lora ()) () =
  let theme = T.resolve { T.empty_look with text_font = "Lora"; head_font = "Lora" } in
  let face = Lfm_office.Fonts.regular fonts "Lora" in
  T.layout theme Lfm_office.Paper.a4 ~text:face ~heading:face

let%fixture doc ?(front = "") body =
  fst
    (Source.read ~key:"d" ~lang:"en" ~file:"d.md"
       ("---\ntitle: Plot Fee Invoice\n" ^ front ^ "---\n" ^ body))

let%fixture no_pictures () = Hashtbl.create 1

let%fixture printed ?(fonts = lora ()) d =
  print ~metrics:(metrics ~fonts ()) ~fonts ~pictures:(no_pictures ()) ~dir:(Sys.getcwd ())
    ~product:"Plot Fees" ~seller:"Fox" d

let%fixture count hay needle =
  let n = String.length needle in
  let rec go i k =
    match Lfm_base.Text.find ~from:i hay needle with Some j -> go (j + n) (k + 1) | None -> k
  in
  if n = 0 then 0 else go 0 0

let%fixture paragraphs n =
  String.concat "\n\n"
    (List.init n (fun k ->
         Printf.sprintf
           "Paragraph %d of the long document holds enough words to fill several lines on the \
            page, so that the whole text runs over more than one sheet of paper when printed."
           k))

let%test "the same document gives the same HTML" =
  let d = doc "# Fees\n\nThe ==plot== fee is due.\n\n---\n\nSecond page." in
  let fonts = lora () and m = metrics () in
  html ~metrics:m ~fonts ~pictures:(no_pictures ()) d
  = html ~metrics:m ~fonts ~pictures:(no_pictures ()) d

let%test "fields are highlighted only when asked" =
  let d = doc "The ==plot== fee is due." in
  let fonts = { Lfm_office.Fonts.faces = []; licences = [] } in
  let m = metrics ~fonts () in
  let plain = html ~metrics:m ~fonts ~pictures:(no_pictures ()) d
  and marked = html ~metrics:m ~fonts ~pictures:(no_pictures ()) ~highlight:true d in
  count plain "#FFFF00" = 0 && count marked "#FFFF00" = 1 && count plain {|class="fill"|} = 1

let%test "a heading inside a box prints as a quote paragraph" =
  let d = doc "> ## Note\n>\n> Pay within 14 days." in
  let fonts = { Lfm_office.Fonts.faces = []; licences = [] } in
  let h = html ~metrics:(metrics ~fonts ()) ~fonts ~pictures:(no_pictures ()) d in
  count h "<h2" = 0
  && count h {|<p class="quote">Note</p>|} = 1
  && count h {|<p class="quote">Pay within 14 days.</p>|} = 1

let%test "pictures are sized to their container, the last column without a gutter" =
  let pictures = Hashtbl.create 1 in
  Hashtbl.replace pictures "images/a.png"
    { Lfm_office.Images.src = "images/a.png"; bytes = "x"; ext = "png"; px = 6000; py = 3000 };
  let fonts = { Lfm_office.Fonts.faces = []; licences = [] } in
  let m = metrics ~fonts () in
  let d = doc "::: columns 1 1\n![A](images/a.png)\n+++\n![A](images/a.png)\n:::\n" in
  let h = html ~metrics:m ~fonts ~pictures d in
  let half = m.text_width /. 2. in
  count h (Printf.sprintf "width:%.1fmm" (half -. gutter)) = 1
  && count h (Printf.sprintf "width:%.1fmm" half) = 1

let%test "the ornament is the face's glyph when it draws it, else a short rule" =
  let fonts = lora () in
  let m = metrics ~fonts () in
  let with_glyph g = { m with theme = { m.theme with ornament = g } } in
  let h g =
    html ~metrics:(with_glyph g) ~fonts ~pictures:(no_pictures ()) (doc "One\n\n***\n\nTwo")
  in
  count (h "·") {|<div class="ornament">·</div>|} = 1
  && count (h "\u{2766}") {|<div class="ornament rule">|} = 1

let%test "a one-page invoice planned on two pages is reported [budget 150ms: one page printed]" =
  let d = doc ~front:"pages: 2\n" "# Invoice\n\nPlot fee: 75 €." in
  match printed d with
  | Ok b ->
      b.pages = 1
      && check d ~paper:Lfm_office.Paper.a4 ~pages:b.pages
         = Some "prints on 1 page; its front matter plans 2."
      && check d ~paper:Lfm_office.Paper.a4 ~pages:2 = None
  | Error _ -> false

let%test "a page break starts a section and a page [budget 150ms: two pages printed]" =
  let d = doc "First page.\n\n---\n\nSecond page." in
  let fonts = lora () in
  let h = html ~metrics:(metrics ~fonts ()) ~fonts ~pictures:(no_pictures ()) d in
  count h "<section>" = 2 && match printed d with Ok b -> b.pages = 2 | Error _ -> false

let%test
    "a long document flows over pages with its header and footer, none on the cover [budget 300ms: \
     three prints of several pages, two rendered]" =
  let body = paragraphs 60 in
  let with_cover = doc ~front:"header: Plot ==Fees==\ncover: true\n" body
  and without = doc ~front:"header: Plot ==Fees==\n" body
  and bare = doc ~front:"footer: none\n" body in
  match (printed with_cover, printed without, printed bare) with
  | Ok a, Ok b, Ok c -> (
      let render (p : Lfm_native.Print.book) =
        Result.map fst (Lfm_native.Print.pages ~scale:0.25 ~format:`Png p.pdf)
      in
      a.pages >= 2 && a.pages = b.pages && a.pages = c.pages
      &&
      match (render a, render b, render c) with
      | Ok (a1 :: a2 :: _), Ok (b1 :: b2 :: _), Ok (_ :: c2 :: _) ->
          (* The cover is bare, the second page carries the running text. *)
          a1.image <> b1.image && a2.image = b2.image && a2.image <> c2.image
      | _ -> false)
  | _ -> false

let%test "a document set in Lora prints in Lora [budget 150ms: one page printed]" =
  let d = doc "# Fees\n\nThe *plot* fee is **due**." in
  let fonts = lora () in
  let h = html ~metrics:(metrics ~fonts ()) ~fonts ~pictures:(no_pictures ()) d in
  count h {|@font-face{font-family:"Lora"|} = 4
  && match printed d with Ok b -> count b.pdf "Lora" > 0 | Error _ -> false

let%test "figures share one width in number columns only: a face's tabular set may widen spaces" =
  let h =
    html ~metrics:(metrics ()) ~fonts:(lora ()) ~pictures:(no_pictures ())
      (doc "| Item | Amount |\n| --- | --- |\n| **Deposit due June 1** | 750.00 |\n")
  in
  let count s sub =
    let rec go i n =
      match Lfm_base.Text.find ~from:i s sub with Some k -> go (k + 1) (n + 1) | None -> n
    in
    go 0 0
  in
  count h {|<td class="fig"|} = 1 && count h "<td style" = 1
