module P = Lfm_lang.Markdown.Paper
module T = Lfm_office.Theme
module B = Lfm_native.Bib
module N = Numbering

type layout = {
  paper : Lfm_office.Paper.t;
  columns : int;
  size : float;
  leading : float;
  width : float;
  column : float;
  gap : float;
  margins : Lfm_native.Print.margins;
  page : float * float;
  measure : float;
}

let pt_of_mm mm = mm *. 72. /. 25.4
let px_of_pt pt = pt *. 96. /. 72.

let layout (theme : T.t) ~(text : Lfm_office.Sfnt.face option) ~(paper : Lfm_office.Paper.t)
    ~columns =
  let columns = if columns = 2 then 2 else 1 in
  let pw = pt_of_mm paper.width_mm and ph = pt_of_mm paper.height_mm in
  let lo, hi = if columns = 2 then (9.5, 10.) else (10., 11.) in
  let size = Float.min hi (Float.max lo theme.base) in
  let avg = match text with Some f when f.avg_char > 0. -> f.avg_char | _ -> 0.5 in
  let char = avg *. size in
  let gap = 18. in
  let side, width =
    if columns = 2 then (54., pw -. 108.)
    else
      (* About 68 characters a line, the middle of the 60 to 75 a column of prose reads best at. *)
      let side = Float.max 54. ((pw -. (68. *. char)) /. 2.) in
      let side = Float.round side in
      (side, pw -. (2. *. side))
  in
  let column = if columns = 2 then (width -. gap) /. 2. else width in
  {
    paper;
    columns;
    size;
    leading = (if columns = 2 then 1.32 else 1.38);
    width;
    column;
    gap;
    margins = { top = 66.; bottom = 66.; inner = side; outer = side };
    page = (pw, ph);
    measure = column /. char;
  }

let math_size l = px_of_pt l.size
let chart_width l = Float.round (px_of_pt l.column)
let web_width = 680.

type input = {
  lang : string;
  style : B.style;
  theme : T.t;
  fonts : Lfm_office.Fonts.t;
  front : Front.t;
  paper : P.t;
  summary : bool;
  numbers : N.t;
  cited : N.cited;
  math : (bool * string, Lfm_native.Math.rendered) Hashtbl.t;
  chart : int -> float -> string option;
  image : string -> string option;
}

type mode = Print of layout | Web

let esc = Lfm_lang.Markdown.Book.escape

let css_string s =
  let b = Buffer.create (String.length s + 2) in
  Buffer.add_char b '"';
  String.iter
    (function
      | ('"' | '\\') as c ->
          Buffer.add_char b '\\';
          Buffer.add_char b c
      | c -> Buffer.add_char b c)
    s;
  Buffer.add_char b '"';
  Buffer.contents b

(* Every face of the text and heading families, inline, in a stable order. *)
let font_faces (fonts : Lfm_office.Fonts.t) (theme : T.t) =
  let b = Buffer.create 4096 in
  List.iter
    (fun family ->
      List.iter
        (fun (f : Lfm_office.Fonts.face) ->
          let mime =
            if Filename.check_suffix (String.lowercase_ascii f.file) ".otf" then "font/otf"
            else "font/ttf"
          in
          Printf.bprintf b
            "@font-face{font-family:%s;src:url(data:%s;base64,%s);font-weight:%d;font-style:%s}\n"
            (css_string family) mime (Lfm_base.Base64.encode f.bytes) f.face.weight
            (if f.face.italic then "italic" else "normal"))
        (List.sort
           (fun (a : Lfm_office.Fonts.face) (b : Lfm_office.Fonts.face) ->
             compare
               (Lfm_office.Sfnt.slot_name a.face.slot, a.file)
               (Lfm_office.Sfnt.slot_name b.face.slot, b.file))
           (Lfm_office.Fonts.of_family fonts family)))
    (T.families theme);
  Buffer.contents b

let family name fallback = if name = "" then fallback else css_string name ^ "," ^ fallback

(* ── Inlines ── *)

type ctx = {
  i : input;
  mode : mode;
  w : N.words;
  called : (string, unit) Hashtbl.t;  (** Labels whose first callout carries the float's anchor. *)
  notes_seen : (string, unit) Hashtbl.t;
}

let svg_math (r : Lfm_native.Math.rendered) =
  let style = Printf.sprintf {|<svg class="math" style="vertical-align:%.2fpx" |} (-.r.depth) in
  match Lfm_base.Text.find r.svg "<svg " with
  | Some 0 -> style ^ String.sub r.svg 5 (String.length r.svg - 5)
  | _ -> r.svg

let math_html c ~display tex =
  match Hashtbl.find_opt c.i.math (display, tex) with
  | Some r -> ( match c.mode with Print _ -> svg_math r | Web -> r.mathml)
  | None -> "<code>" ^ esc tex ^ "</code>"

(* A prefix ("see") goes inside the citation's opening bracket. *)
let with_prefix prefix html =
  if prefix = "" then html
  else if String.length html > 0 && (html.[0] = '(' || html.[0] = '[') then
    String.make 1 html.[0] ^ esc prefix ^ " " ^ String.sub html 1 (String.length html - 1)
  else esc prefix ^ " " ^ html

(* No line breaks around a relation in running text: "p < .001", "n = 15" stay whole. *)
let ties s =
  List.fold_left
    (fun s op -> Lfm_base.Text.replace_all s ~sub:(" " ^ op ^ " ") ~by:("\u{A0}" ^ op ^ "\u{A0}"))
    s
    [ "="; "<"; ">"; "\u{2264}"; "\u{2265}"; "\u{00B1}"; "\u{2248}"; "\u{00D7}" ]

(* A reference's links may break after a slash or a point, never inside a word. *)
let breakable_links html =
  let b = Buffer.create (String.length html + 32) in
  let n = String.length html in
  let in_tag = ref false and in_a = ref false in
  let i = ref 0 in
  while !i < n do
    let c = html.[!i] in
    if c = '<' then (
      in_tag := true;
      if Lfm_base.Text.at html !i "<a " then in_a := true
      else if Lfm_base.Text.at html !i "</a>" then in_a := false);
    Buffer.add_char b c;
    if c = '>' then in_tag := false
    else if !in_a && (not !in_tag) && (c = '/' || c = '.') && !i + 1 < n && html.[!i + 1] <> '<'
    then Buffer.add_string b "<wbr>";
    incr i
  done;
  Buffer.contents b

let rec inlines c b (l : P.inline list) = List.iter (inline c b) l

and inline c b = function
  | P.Text s -> Buffer.add_string b (esc (ties s))
  | Emph l ->
      Buffer.add_string b "<em>";
      inlines c b l;
      Buffer.add_string b "</em>"
  | Strong l ->
      Buffer.add_string b "<strong>";
      inlines c b l;
      Buffer.add_string b "</strong>"
  | Code s -> Printf.bprintf b "<code>%s</code>" (esc s)
  | Link { target; text } ->
      Printf.bprintf b {|<a class="url" href="%s">|} (esc target);
      inlines c b text;
      Buffer.add_string b "</a>"
  | Math { tex; display; _ } -> Buffer.add_string b (math_html c ~display tex)
  | Cite { items; narrative; line } -> (
      let first = match items with x :: _ -> x.key | [] -> "" in
      let prefix = match items with x :: _ -> x.prefix | [] -> "" in
      match N.citation c.i.cited items narrative line with
      | Some cit when cit.html <> "" ->
          Printf.bprintf b {|<a class="cite" href="#ref-%s">%s</a>|} (esc first)
            (with_prefix prefix cit.html)
      | _ ->
          Printf.bprintf b "[%s]"
            (esc (String.concat "; " (List.map (fun (x : P.cite) -> "@" ^ x.key) items))))
  | Ref { refs; _ } ->
      List.iter
        (function
          | N.Plain s -> Buffer.add_string b (esc s)
          | N.Num (id, n) ->
              let anchor =
                if Hashtbl.mem c.called id then ""
                else (
                  Hashtbl.replace c.called id ();
                  Printf.sprintf {| id="ref-%s"|} (esc id))
              in
              Printf.bprintf b {|<a class="xref" href="#%s"%s>%s</a>|} (esc id) anchor (esc n))
        (N.callout c.w c.i.numbers refs)
  | Note { label; _ } -> (
      match List.assoc_opt label c.i.numbers.notes with
      | Some n ->
          let id =
            if Hashtbl.mem c.notes_seen label then ""
            else (
              Hashtbl.replace c.notes_seen label ();
              Printf.sprintf {| id="fnref-%d"|} n)
          in
          Printf.bprintf b {|<a class="fnref" href="#fn-%d"%s><sup>%d</sup></a>|} n id n
      | None -> ())

let inline_html c l =
  let b = Buffer.create 128 in
  inlines c b l;
  Buffer.contents b

(* ── Tables: numbers aligned on the decimal mark ── *)

let decimal_mark lang =
  match String.lowercase_ascii (List.hd (String.split_on_char '-' lang)) with
  | "en" | "ja" | "zh" | "ko" | "he" | "th" -> '.'
  | _ -> ','

(* A cell that is one number: sign or minus, digits with group marks, a decimal part, a percent or
   a short unit after it. Its integer part and its decimal part with the mark. *)
let split_number ~mark s =
  let s = String.trim s in
  let n = String.length s in
  if n = 0 then None
  else
    let i = ref 0 in
    let skip pfx = if Lfm_base.Text.at s !i pfx then i := !i + String.length pfx in
    skip "\u{2212}";
    skip "-";
    skip "+";
    skip "<";
    skip ">";
    let start_digits = !i in
    while
      !i < n
      && ((s.[!i] >= '0' && s.[!i] <= '9')
         || (s.[!i] = ',' && mark = '.')
         || (s.[!i] = '.' && mark = ',')
         || Lfm_base.Text.at s !i "\u{202F}" || Lfm_base.Text.at s !i "\u{A0}")
    do
      if s.[!i] < '\x80' then incr i else i := !i + if Lfm_base.Text.at s !i "\u{A0}" then 2 else 3
    done;
    let int_end = !i in
    if !i < n && s.[!i] = mark then (
      incr i;
      while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do
        incr i
      done);
    let num_end = !i in
    let rest = String.sub s num_end (n - num_end) in
    let has_digit =
      let d = ref false in
      for k = start_digits to num_end - 1 do
        if s.[k] >= '0' && s.[k] <= '9' then d := true
      done;
      !d
    in
    if has_digit && (rest = "" || rest = "%" || rest = "\u{A0}%" || rest = "\u{202F}%") then
      Some (String.sub s 0 int_end, String.sub s int_end (n - int_end))
    else None

let table_html c b (t : P.ptable) =
  let mark = decimal_mark c.i.lang in
  let ncols = List.length t.head in
  let col k = List.map (fun row -> P.plain (List.nth row k)) t.rows in
  let numeric =
    Array.init ncols (fun k ->
        let cells = List.filter (fun s -> String.trim s <> "") (col k) in
        cells <> [] && List.for_all (fun s -> split_number ~mark s <> None) cells)
  in
  (* The longest decimal part of each numeric column, as invisible digits pad the shorter ones. *)
  let frac =
    Array.init ncols (fun k ->
        if not numeric.(k) then 0
        else
          List.fold_left
            (fun m s ->
              match split_number ~mark s with
              | Some (_, f) -> max m (Lfm_base.Utf8.length f)
              | None -> m)
            0 (col k))
  in
  let align k =
    match List.nth_opt t.align k with
    | Some (Some Lfm_lang.Markdown.Right) -> " class=\"r\""
    | Some (Some Center) -> " class=\"c\""
    | _ -> if numeric.(k) then " class=\"n\"" else ""
  in
  Buffer.add_string b {|<table class="booktabs"><thead><tr>|};
  List.iteri (fun k h -> Printf.bprintf b "<th%s>%s</th>" (align k) (inline_html c h)) t.head;
  Buffer.add_string b "</tr></thead><tbody>";
  List.iter
    (fun row ->
      Buffer.add_string b "<tr>";
      List.iteri
        (fun k cell ->
          if numeric.(k) then
            match split_number ~mark (P.plain cell) with
            | Some (ip, fp) ->
                let pad = frac.(k) - Lfm_base.Utf8.length fp in
                Printf.bprintf b "<td%s>%s%s%s</td>" (align k) (esc ip) (esc fp)
                  (if pad > 0 then
                     Printf.sprintf {|<span class="pad">%s</span>|}
                       ((if fp = "" then String.make 1 mark else "")
                       ^ String.make (pad - if fp = "" then 1 else 0) '0')
                   else "")
            | None -> Printf.bprintf b "<td%s>%s</td>" (align k) (inline_html c cell)
          else
            (* A short label keeps to one line; Blitz shares a table's spare width evenly. *)
            let short = Lfm_base.Utf8.length (P.plain cell) <= 24 in
            Printf.bprintf b "<td%s>%s</td>"
              (if short && align k = "" then {| class="s"|} else align k)
              (inline_html c cell))
        row;
      Buffer.add_string b "</tr>")
    t.rows;
  Buffer.add_string b "</tbody></table>"

(* ── Captions ── *)

type float_kind = Fig_float | Tbl_float

let caption c kind number (cap : P.inline list) =
  let label =
    match kind with
    | Fig_float -> if c.i.style = B.Ieee then c.w.figure_short else c.w.figure
    | Tbl_float -> c.w.table_label
  in
  let label = match number with Some n -> label ^ "\u{A0}" ^ n | None -> label in
  if c.i.style = B.Apa then
    Printf.sprintf
      {|<figcaption class="apa"><span class="cl">%s</span><span class="ct">%s</span></figcaption>|}
      (esc label) (inline_html c cap)
  else
    Printf.sprintf {|<figcaption><span class="cl">%s.</span> %s</figcaption>|} (esc label)
      (inline_html c cap)

(* ── Blocks ── *)

let width_share pairs =
  match List.assoc_opt "width" pairs with
  | Some w ->
      let w = String.trim w in
      let n = String.length w in
      let num s = Option.map (fun f -> Float.max 0.1 (Float.min 1. f)) (float_of_string_opt s) in
      if n > 1 && w.[n - 1] = '%' then
        Option.map (fun f -> f /. 100.) (float_of_string_opt (String.sub w 0 (n - 1)))
        |> Option.map (fun f -> Float.max 0.1 (Float.min 1. f))
      else num w
  | None -> None

let floated c b ~line ~id kind number ~cap content =
  let attrs =
    (match id with Some id -> Printf.sprintf {| id="%s"|} (esc id) | None -> "")
    ^
    match (c.mode, id) with
    | Print _, Some id when List.mem_assoc id c.i.numbers.first_callout ->
        Printf.sprintf {| data-ref="ref-%s"|} (esc id)
    | _ -> ""
  in
  ignore line;
  let cls = match kind with Fig_float -> "figure" | Tbl_float -> "table" in
  let cls = match c.mode with Print _ -> cls ^ " float" | Web -> cls in
  let capt = caption c kind number cap in
  let above = c.i.style = B.Apa || kind = Tbl_float in
  Printf.bprintf b {|<figure class="%s"%s>%s%s%s</figure>|} cls attrs
    (if above then capt else "")
    content
    (if above then "" else capt)

let heading_number c line =
  match List.assoc_opt line c.i.numbers.sections with Some n -> n | None -> ""

let rec block c b (bl : P.block) =
  match bl.kind with
  | Heading { level; text; id; _ } ->
      let n = heading_number c bl.line in
      let tag = Printf.sprintf "h%d" (min 3 level) in
      Printf.bprintf b "<%s%s>%s%s</%s>" tag
        (match id with
        | Some id when id <> "appendix" -> Printf.sprintf {| id="%s"|} (esc id)
        | _ -> "")
        (if n = "" then "" else Printf.sprintf "<span class=\"sn\">%s</span>\u{2002}" (esc n))
        (inline_html c text) tag
  | Para l -> Printf.bprintf b "<p>%s</p>" (inline_html c l)
  | Equation { tex; id } ->
      let n = match id with Some id -> N.number c.i.numbers id | None -> None in
      Printf.bprintf b
        {|<div class="eq"%s><span class="l"></span><span class="m">%s</span><span class="n">%s</span></div>|}
        (match id with Some id -> Printf.sprintf {| id="%s"|} (esc id) | None -> "")
        (math_html c ~display:true tex)
        (match n with Some n -> "(" ^ esc n ^ ")" | None -> "")
  | Figure { src; caption = cap; id; pairs } ->
      let share = Option.value ~default:1. (width_share pairs) in
      let url = match c.mode with Print _ -> Some src | Web -> c.i.image src in
      let content =
        match url with
        | Some u ->
            Printf.sprintf {|<img src="%s" alt="%s" style="width:%.0f%%">|} (esc u)
              (esc (P.plain cap))
              (share *. 100.)
        | None -> ""
      in
      floated c b ~line:bl.line ~id Fig_float (N.block_number c.i.numbers bl.line) ~cap content
  | Chart { caption = cap; id; _ } ->
      let width = match c.mode with Print l -> chart_width l | Web -> web_width in
      let content =
        Option.value ~default:"" (c.i.chart bl.line width) |> fun h ->
        {|<div class="chart">|} ^ h ^ "</div>"
      in
      floated c b ~line:bl.line ~id Fig_float (N.block_number c.i.numbers bl.line) ~cap content
  | Table { table; caption = cap; id } ->
      let tb = Buffer.create 512 in
      table_html c tb table;
      floated c b ~line:bl.line ~id Tbl_float
        (N.block_number c.i.numbers bl.line)
        ~cap (Buffer.contents tb)
  | Listing { text; _ } -> Printf.bprintf b "<pre><code>%s</code></pre>" (esc text)
  | List { ordered; items } ->
      let tag = if ordered then "ol" else "ul" in
      Printf.bprintf b "<%s>" tag;
      List.iter
        (fun bs ->
          Buffer.add_string b "<li>";
          (* A tight item's paragraph reads as the item itself. *)
          (match bs with
          | [ { P.kind = Para l; _ } ] -> inlines c b l
          | bs -> List.iter (block c b) bs);
          Buffer.add_string b "</li>")
        items;
      Printf.bprintf b "</%s>" tag
  | Quote bs ->
      Buffer.add_string b "<blockquote>";
      List.iter (block c b) bs;
      Buffer.add_string b "</blockquote>"
  | Footnote _ -> ()

(* The footnotes' definitions by label. *)
let footnotes (paper : P.t) =
  let out = ref [] in
  P.walk
    (fun (bl : P.block) ->
      match bl.kind with Footnote { label; text } -> out := (label, text) :: !out | _ -> ())
    paper.blocks;
  List.rev !out

let notes_in (bl : P.block) =
  let out = ref [] in
  P.iter_inlines (function P.Note { label; _ } -> out := label :: !out | _ -> ()) [ bl ];
  List.rev !out

let aside c b label =
  match (List.assoc_opt label c.i.numbers.notes, List.assoc_opt label (footnotes c.i.paper)) with
  | Some n, Some text ->
      Printf.bprintf b {|<aside class="footnote" id="fn-%d"><p><sup>%d</sup>%s%s</p></aside>|} n n
        "\u{2009}" (inline_html c text)
  | _ -> ()

(* ── The title block ── *)

let authors_short ?(lang = "en") (f : Front.t) =
  let fam (a : Front.author) =
    if a.organization then a.name
    else
      match List.rev (String.split_on_char ' ' (String.trim a.name)) with
      | x :: _ -> x
      | [] -> a.name
  in
  match f.authors with
  | [] -> ""
  | [ a ] -> fam a
  | [ a; b ] -> fam a ^ " " ^ (N.words lang).and_ ^ " " ^ fam b
  | a :: _ -> fam a ^ " et al."

(* Paragraphs of a text: blank lines between them. *)
let paragraphs s =
  let lines = String.split_on_char '\n' s in
  let rec go cur acc = function
    | [] -> List.rev (if cur = [] then acc else String.concat " " (List.rev cur) :: acc)
    | l :: rest when String.trim l = "" ->
        go [] (if cur = [] then acc else String.concat " " (List.rev cur) :: acc) rest
    | l :: rest -> go (String.trim l :: cur) acc rest
  in
  go [] [] lines

let title_block c b =
  let f = c.i.front in
  Buffer.add_string b {|<header class="span titleblock">|};
  Printf.bprintf b {|<p class="title">%s</p>|} (esc f.title);
  if f.subtitle <> "" then Printf.bprintf b {|<p class="subtitle">%s</p>|} (esc f.subtitle);
  (* Affiliations numbered in order of first mention. *)
  let affils =
    List.fold_left
      (fun acc (a : Front.author) ->
        if a.affiliation = "" || List.mem a.affiliation acc then acc else acc @ [ a.affiliation ])
      [] f.authors
  in
  let index a =
    let rec go k = function [] -> 0 | x :: r -> if x = a then k else go (k + 1) r in
    go 1 affils
  in
  let several = List.length affils > 1 in
  if f.authors <> [] then (
    Buffer.add_string b {|<p class="authors">|};
    List.iteri
      (fun k (a : Front.author) ->
        if k > 0 then Buffer.add_string b ", ";
        Buffer.add_string b (esc a.name);
        let marks =
          (if several && a.affiliation <> "" then [ string_of_int (index a.affiliation) ] else [])
          @ if a.corresponding then [ "*" ] else []
        in
        if marks <> [] then Printf.bprintf b "<sup>%s</sup>" (String.concat "," marks))
      f.authors;
    Buffer.add_string b "</p>";
    if affils <> [] then (
      Buffer.add_string b {|<p class="affils">|};
      List.iteri
        (fun k a ->
          if k > 0 then Buffer.add_string b "<br>";
          if several then Printf.bprintf b "<sup>%d</sup>\u{2009}" (k + 1);
          Buffer.add_string b (esc a))
        affils;
      Buffer.add_string b "</p>");
    let meta =
      List.filter_map
        (fun (a : Front.author) ->
          if a.corresponding && a.email <> "" then
            Some
              (Printf.sprintf {|<sup>*</sup>%s: <a class="url" href="mailto:%s">%s</a>|}
                 (esc c.w.corresponding) (esc a.email) (esc a.email))
          else None)
        f.authors
      @ List.filter_map
          (fun (a : Front.author) ->
            if a.orcid = "" then None
            else
              let id =
                match Lfm_base.Text.find a.orcid "orcid.org/" with
                | Some k -> String.sub a.orcid (k + 10) (String.length a.orcid - k - 10)
                | None -> String.trim a.orcid
              in
              Some
                (Printf.sprintf {|%s: ORCID <a class="url" href="https://orcid.org/%s">%s</a>|}
                   (esc a.name) (esc id) (esc id)))
          f.authors
    in
    if meta <> [] then Printf.bprintf b {|<p class="meta">%s</p>|} (String.concat "<br>" meta));
  let dated =
    List.filter (( <> ) "")
      [ f.date; (if f.version = "" then "" else c.w.version ^ "\u{A0}" ^ f.version) ]
  in
  if dated <> [] then
    Printf.bprintf b {|<p class="meta">%s</p>|} (esc (String.concat " \u{00B7} " dated));
  (* The abstract: the front matter's, or the leading section's paragraphs. *)
  let label = if c.i.summary then c.w.summary else c.w.abstract in
  let paras =
    if f.abstract <> "" then
      List.filter_map
        (fun p ->
          let p = String.trim p in
          if p = "" then None else Some (esc (String.concat " " (String.split_on_char '\n' p))))
        (paragraphs f.abstract)
    else
      match c.i.numbers.abstract_section with
      | None -> []
      | Some line ->
          let rec after = function
            | (bl : P.block) :: rest when bl.line = line -> take rest
            | _ :: rest -> after rest
            | [] -> []
          and take = function
            | { P.kind = P.Para l; _ } :: rest -> inline_html c l :: take rest
            | _ -> []
          in
          after c.i.paper.blocks
  in
  if paras <> [] then (
    Buffer.add_string b {|<div class="abstract">|};
    List.iteri
      (fun k p ->
        if k = 0 then Printf.bprintf b {|<p><span class="al">%s</span> %s</p>|} (esc label) p
        else Printf.bprintf b "<p>%s</p>" p)
      paras;
    if f.keywords <> [] then
      Printf.bprintf b {|<p class="kw"><span class="al">%s</span> %s</p>|} (esc c.w.keywords)
        (esc (String.concat "; " f.keywords));
    Buffer.add_string b "</div>")
  else if f.keywords <> [] then
    Printf.bprintf b {|<p class="kw"><span class="al">%s</span> %s</p>|} (esc c.w.keywords)
      (esc (String.concat "; " f.keywords));
  Buffer.add_string b "</header>"

(* ── The reference list ── *)

let references c b =
  if c.i.cited.bibliography <> [] then (
    Printf.bprintf b {|<h1 id="references">%s</h1><div class="refs">|} (esc c.w.references);
    List.iter
      (fun (r : B.reference) ->
        Printf.bprintf b {|<p class="ref%s" id="ref-%s">%s%s</p>|}
          (if r.label = "" then " hang" else "")
          (esc r.key)
          (if r.label = "" then "" else Printf.sprintf {|<span class="lab">%s</span>|} r.label)
          (breakable_links r.html))
      c.i.cited.bibliography;
    Buffer.add_string b "</div>")

(* A heading that only names the reference list: the list goes there. *)
let reference_names =
  [ "references"; "literatur"; "literaturverzeichnis"; "références"; "referencias"; "bibliography" ]

let is_references_heading (bl : P.block) =
  match bl.kind with
  | Heading { text; _ } ->
      List.mem (String.lowercase_ascii (String.trim (P.plain text))) reference_names
  | _ -> false

(* ── Pages ── *)

(* $tokens of a style sheet filled from a list; an unknown token stays as written. *)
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

let print_style =
  {|html,body{margin:0;background:#fff}
body{font:$size/$lead $text;color:$ink;hyphens:auto;font-kerning:normal;font-variant-ligatures:common-ligatures}
section{margin:0;padding:0}
p{margin:0;text-align:justify;text-indent:1.2em;orphans:2;widows:2}
h1,h2,h3{font-family:$heading;text-align:left;hyphens:manual;break-after:avoid;margin:0;line-height:1.25}
h1{font-size:$h1;font-weight:700;padding:$h1top 0 $h1bottom}
h2{font-size:$h2;font-weight:700;padding:$h2top 0 $h2bottom}
h3{font-size:$size;font-weight:400;font-style:italic;padding:$h2top 0 $h3bottom}
h1+p,h2+p,h3+p,.eq+p,ul+p,ol+p{text-indent:0}
.titleblock{padding-bottom:$h1top}
.titleblock p{text-indent:0;text-align:left;hyphens:manual}
.title{font-family:$heading;font-size:$title;line-height:1.2;font-weight:700;padding-bottom:4pt}
.subtitle{font-size:$sub;line-height:1.3;padding-bottom:4pt;color:$muted}
.authors{padding-top:8pt;font-size:$sub}
.affils,.meta{font-size:$small;line-height:1.35;color:$muted;padding-top:3pt}
.abstract{margin-top:12pt;padding:7pt 0 8pt;border-top:.6pt solid $stroke;border-bottom:.6pt solid $stroke;font-size:$abs;line-height:1.36}
.titleblock .abstract p{text-align:justify;hyphens:auto}
.titleblock .abstract p+p{text-indent:1.2em}
.al{font-family:$heading;font-weight:700;padding-right:.45em}
.titleblock .abstract p.kw{text-indent:0;text-align:left;padding-top:5pt}
figure{margin:0;padding:2pt 0 14pt;break-inside:avoid}
figure img{display:block;margin:0 auto}
.chart{display:flex;justify-content:center}
figcaption{font-size:$small;line-height:1.32;text-align:left;hyphens:auto;padding-top:6pt}
figure.table figcaption,figcaption.apa{padding:0 0 6pt}
figcaption .cl{font-weight:700}
figcaption.apa .cl{display:block}
figcaption.apa .ct{display:block;font-style:italic}
table{border-collapse:collapse;width:100%;margin:0;font-size:$small;line-height:1.3;font-variant-numeric:tabular-nums lining-nums}
table.booktabs{border-top:1pt solid $ink;border-bottom:1pt solid $ink}
th{font-weight:400;border-bottom:.5pt solid $ink;padding:4pt 7pt 3pt;text-align:left;vertical-align:bottom}
td{padding:1.5pt 7pt;text-align:left;vertical-align:top}
tbody tr:first-child td{padding-top:4pt}
tbody tr:last-child td{padding-bottom:4pt}
td.n,th.n,td.r,th.r{text-align:right;white-space:nowrap}
td.c,th.c{text-align:center}
td.s,th{white-space:nowrap}
.pad{visibility:hidden}
.eq{display:flex;align-items:center;padding:5pt 0;break-inside:avoid}
.eq .l,.eq .n{flex:0 0 2.6em}
.eq .m{flex:1 1 auto;text-align:center}
.eq .n{text-align:right}
svg.math{display:inline-block}
ul,ol{margin:0;padding:0 0 0 1.4em}
li{text-align:justify}
blockquote{margin:0;padding:0 0 0 1.2em}
pre{font-size:.85em;white-space:pre-wrap;margin:4pt 0}
aside.footnote{font-size:$note;line-height:1.3}
aside.footnote p{text-indent:0;text-align:left}
a{color:inherit;text-decoration:none}
a.url,.refs a{color:$accent}
.refs p{text-indent:0;text-align:left;hyphens:manual;font-size:$refs;line-height:1.32;padding-bottom:3pt}
.refs p.hang{padding-left:1.4em;text-indent:-1.4em}
.refs p .lab{display:inline-block;min-width:2.2em}
|}

let web_style =
  {|html{background:#fff}
body{margin:0;font:18px/1.6 $text;color:$ink;font-kerning:normal}
main{max-width:$maxw;margin:0 auto;padding:48px 20px 80px}
p{margin:0 0 .9em;hyphens:auto}
h1,h2,h3{font-family:$heading;line-height:1.25;margin:1.6em 0 .5em}
h1{font-size:1.35em}
h2{font-size:1.15em}
h3{font-size:1em;font-style:italic;font-weight:400}
.title{font-family:$heading;font-size:2em;line-height:1.2;font-weight:700;margin:0 0 .3em}
.subtitle{font-size:1.2em;color:$muted}
.authors{margin:1em 0 .2em}
.affils,.meta{font-size:.9em;color:$muted;margin:.2em 0}
.abstract{margin:1.6em 0;padding:1em 0;border-top:1px solid $stroke;border-bottom:1px solid $stroke}
.al{font-family:$heading;font-weight:700;padding-right:.4em}
figure{margin:1.6em 0}
figure img{display:block;margin:0 auto;max-width:100%;height:auto}
.chart{overflow-x:auto;display:flex;justify-content:center}
figcaption{font-size:.9em;line-height:1.45;margin-top:.5em}
figure.table figcaption,figcaption.apa{margin:0 0 .5em}
figcaption .cl{font-weight:700}
figcaption.apa .cl,figcaption.apa .ct{display:block}
figcaption.apa .ct{font-style:italic}
figure.table{overflow-x:auto}
table{border-collapse:collapse;margin:0 auto;font-size:.92em;font-variant-numeric:tabular-nums lining-nums;border-top:1.5px solid $ink;border-bottom:1.5px solid $ink}
th{font-weight:400;border-bottom:1px solid $ink;padding:.3em .7em;text-align:left}
td{padding:.2em .7em}
td.n,th.n,td.r,th.r{text-align:right;white-space:nowrap}
td.c,th.c{text-align:center}
.pad{visibility:hidden}
.eq{display:flex;align-items:center;margin:1em 0}
.eq .l,.eq .n{flex:0 0 3em}
.eq .m{flex:1;text-align:center;overflow-x:auto}
.eq .n{text-align:right}
a{color:$accent}
a.cite,a.xref,a.fnref{text-decoration:none}
.refs p{padding-left:1.5em;text-indent:-1.5em;font-size:.92em;margin:0 0 .5em}
.refs p .lab{display:inline-block;min-width:2.5em;text-indent:0}
.refs a{overflow-wrap:anywhere}
.notes{font-size:.9em;border-top:1px solid $stroke;margin-top:2em;padding-top:1em}
|}

let style ~(theme : T.t) mode =
  let text = family theme.text "serif" in
  let heading = family (if theme.heading = "" then theme.text else theme.heading) "serif" in
  let pt v = Printf.sprintf "%.2fpt" v in
  let common =
    [
      ("text", text);
      ("heading", heading);
      ("ink", theme.ink);
      ("muted", theme.muted);
      ("stroke", theme.stroke);
      ("accent", theme.accent);
    ]
  in
  match mode with
  | Print l ->
      let s = l.size in
      fill
        (common
        @ [
            ("size", pt s);
            ("lead", Printf.sprintf "%.2f" l.leading);
            ("h1", pt (s *. 1.2));
            ("h2", pt (s *. 1.05));
            ("h1top", pt (s *. 1.1));
            ("h1bottom", pt (s *. 0.45));
            ("h2top", pt (s *. 0.8));
            ("h2bottom", pt (s *. 0.3));
            ("h3bottom", pt (s *. 0.15));
            ("title", pt (s *. 1.75));
            ("sub", pt (s *. 1.1));
            ("small", pt (s *. 0.86));
            ("abs", pt (s *. 0.92));
            ("note", pt (s *. 0.8));
            ("refs", pt (s *. 0.88));
          ])
        print_style
  | Web -> fill (common @ [ ("maxw", Printf.sprintf "%.0fpx" web_width) ]) web_style

let document c ~body =
  let theme = c.i.theme in
  Printf.sprintf
    {|<!doctype html><html lang="%s"><head><meta charset="utf-8">%s<title>%s</title><style>%s%s</style></head><body>%s</body></html>|}
    (esc c.i.lang)
    (match c.mode with
    | Web -> {|<meta name="viewport" content="width=device-width, initial-scale=1">|}
    | Print _ -> "")
    (esc c.i.front.title) (font_faces c.i.fonts theme) (style ~theme c.mode) body

let body c =
  let b = Buffer.create 65536 in
  let skip_until_heading = ref false in
  let placed_refs = ref false in
  let emitted = Hashtbl.create 8 in
  let web = c.mode = Web in
  (match c.mode with
  | Print _ -> Buffer.add_string b {|<section id="paper">|}
  | Web -> Buffer.add_string b "<main>");
  title_block c b;
  let blocks = c.i.paper.blocks in
  let rec go = function
    | [] -> ()
    | (bl : P.block) :: rest ->
        (match bl.kind with
        | Heading { id = Some "appendix"; _ } ->
            if not !placed_refs then (
              references c b;
              placed_refs := true);
            if not web then Buffer.add_string b {|</section><section id="appendix">|};
            skip_until_heading := false;
            block c b bl
        | Heading _ when Some bl.line = c.i.numbers.abstract_section -> skip_until_heading := true
        | Heading _ when is_references_heading bl && not !placed_refs ->
            skip_until_heading := false;
            references c b;
            placed_refs := true;
            skip_until_heading := true
        | Heading _ ->
            skip_until_heading := false;
            block c b bl
        | _ when !skip_until_heading -> ()
        | Footnote _ -> ()
        | _ ->
            block c b bl;
            (* Each note's text follows the block of its first reference: the paginator sets it at
               the foot of that column. *)
            if not web then
              List.iter
                (fun l ->
                  if not (Hashtbl.mem emitted l) then (
                    Hashtbl.replace emitted l ();
                    aside c b l))
                (notes_in bl));
        go rest
  in
  go blocks;
  if not !placed_refs then references c b;
  if web && c.i.numbers.notes <> [] then (
    Buffer.add_string b {|<section class="notes"><ol>|};
    List.iter
      (fun (label, n) ->
        match List.assoc_opt label (footnotes c.i.paper) with
        | Some text ->
            Printf.bprintf b {|<li id="fn-%d">%s <a href="#fnref-%d">↩</a></li>|} n
              (inline_html c text) n
        | None -> ())
      c.i.numbers.notes;
    Buffer.add_string b "</ol></section>");
  Buffer.add_string b (if web then "</main>" else "</section>");
  Buffer.contents b

let make i mode =
  let c =
    { i; mode; w = N.words i.lang; called = Hashtbl.create 16; notes_seen = Hashtbl.create 8 }
  in
  document c ~body:(body c)

let print i l = make i (Print l)
let web i = make i Web

let running (i : input) =
  let short = if i.front.short_title <> "" then i.front.short_title else i.front.title in
  let authors = authors_short ~lang:i.lang i.front in
  let rgb hex =
    let h = String.sub hex 1 6 in
    let v k = int_of_string ("0x" ^ String.sub h (k * 2) 2) in
    try (v 0, v 1, v 2) with _ -> (90, 90, 90)
  in
  ( {
      Lfm_native.Print.header = "{section}";
      footer = "{page}";
      size = 8.;
      color = (try rgb i.theme.muted with _ -> (90, 90, 90));
      distance = 34.;
      bare_first = true;
    },
    ((if authors = "" then short else authors ^ " \u{00B7} " ^ short), "{page}") )

let pdf i l ~review ~dir =
  let r, even = running i in
  let author = String.concat ", " (List.map (fun (a : Front.author) -> a.name) i.front.authors) in
  Lfm_native.Print.book ~running:r ~even ~mirror:true ~columns:l.columns ~column_gap:l.gap
    ~footnotes:true ~floats:true
    ~line_numbers:(if review then 5 else 0)
    ~html:(print i l) ~base:dir ~lang:i.lang ~title:i.front.title ~author ~size:l.page
    ~margins:l.margins ~profile:`Screen ~numbers:false ()

(* ── Tests ── *)

let%test "numbers split at the decimal mark of the language; text is no number" =
  split_number ~mark:'.' "12.34" = Some ("12", ".34")
  && split_number ~mark:'.' "1,234.5" = Some ("1,234", ".5")
  && split_number ~mark:'.' "\u{2212}0.5" = Some ("\u{2212}0", ".5")
  && split_number ~mark:'.' "45%" = Some ("45", "%")
  && split_number ~mark:',' "3,14" = Some ("3", ",14")
  && split_number ~mark:'.' "OCaml" = None
  && split_number ~mark:'.' "2.1 (0.3)" = None

let%fixture input ?(style = B.Apa) body =
  let paper = P.read ~lang:"en" ("---\ntitle: T\n---\n" ^ body) in
  let front, _ = Front.read paper in
  let numbers = Numbering.make paper ~has_front_abstract:true in
  {
    lang = "en";
    style;
    theme = T.base;
    fonts = { Lfm_office.Fonts.faces = []; licences = [] };
    front;
    paper;
    summary = false;
    numbers;
    cited = { citations = []; bibliography = []; error = None };
    math = Hashtbl.create 1;
    chart = (fun _ _ -> None);
    image = (fun _ -> None);
  }

let%fixture between s a b =
  match Lfm_base.Text.find s a with
  | Some i -> ( match Lfm_base.Text.find ~from:i s b with Some j -> j > i | None -> false)
  | None -> false

let%test "captions: APA above figures and tables, other styles below figures and above tables" =
  let body =
    "See @fig:a and @tbl:t.\n\n\
     ![A plot.](images/a.png){#fig:a}\n\n\
     | A |\n\
     |---|\n\
     | 1.5 |\n\
     : A table. {#tbl:t}\n"
  in
  let l = layout T.base ~text:None ~paper:Lfm_office.Paper.a4 ~columns:1 in
  let apa = print (input body) l and ieee = print (input ~style:B.Ieee body) l in
  between apa "Figure\u{A0}1" "<img"
  && between apa "Table\u{A0}1" "<table"
  && between ieee "<img" "Fig.\u{A0}1."
  && between ieee "Table\u{A0}1." "<table"
  && Lfm_base.Text.contains apa {|data-ref="ref-fig:a"|}
  && Lfm_base.Text.contains apa {|<a class="xref" href="#fig:a" id="ref-fig:a">1</a>|}

let%test "a one-column page holds 60 to 75 characters a line; two columns about half" =
  let one = layout T.base ~text:None ~paper:Lfm_office.Paper.a4 ~columns:1
  and two = layout T.base ~text:None ~paper:Lfm_office.Paper.letter ~columns:2 in
  one.measure >= 60. && one.measure <= 75. && two.measure >= 40. && two.measure < 60.
  && one.size >= 10. && one.size <= 11.
