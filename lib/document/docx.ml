module M = Lfm_lang.Markdown
module T = Lfm_office.Theme
module S = Lfm_office.Sfnt

(* ── Units ── *)

let twips mm = Float.to_int (Float.round (mm *. 1440. /. 25.4))
let pt_twips pt = Float.to_int (Float.round (pt *. 20.))
let half_pt pt = Float.to_int (Float.round (pt *. 2.))
let eighths pt = max 2 (Float.to_int (Float.round (pt *. 8.)))
let emu mm = Float.to_int (Float.round (mm *. 36000.))
let mm_of_twips tw = float_of_int tw *. 25.4 /. 1440.

(* Text and attribute values: the five specials escaped, characters XML 1.0 cannot hold dropped. *)
let add_esc b s =
  String.iter
    (fun c ->
      match c with
      | '&' -> Buffer.add_string b "&amp;"
      | '<' -> Buffer.add_string b "&lt;"
      | '>' -> Buffer.add_string b "&gt;"
      | '"' -> Buffer.add_string b "&#34;"
      | '\'' -> Buffer.add_string b "&#39;"
      | '\t' | '\n' | '\r' -> Buffer.add_char b c
      | c when Char.code c < 0x20 -> ()
      | c -> Buffer.add_char b c)
    s

let esc s =
  let b = Buffer.create (String.length s + 8) in
  add_esc b s;
  Buffer.contents b

let decl = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"

let ns_w =
  {|xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"|}

let ns_d =
  {| xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"|}

let rel_ns = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"

(* ── Embedded faces ── *)

type font_part = { data : string; crc : int32; size : int }

type family = {
  name : string;
  key : string;
  regular : S.face option;
  serif : bool;
  slots : (S.slot * font_part) list;  (** Regular, Bold, Italic, BoldItalic, as present *)
}

type embedded = family list

let slots = [ S.Regular; S.Bold; S.Italic; S.Bold_italic ]

let embed (fonts : Lfm_office.Fonts.t) ~families =
  let families =
    List.fold_left (fun acc f -> if List.mem f acc then acc else f :: acc) [] families |> List.rev
  in
  let picked =
    List.map
      (fun name ->
        let key = S.font_key name in
        let faces = Lfm_office.Fonts.of_family fonts name in
        let chosen =
          List.filter_map
            (fun slot ->
              List.find_map
                (fun (f : Lfm_office.Fonts.face) ->
                  if f.face.slot = slot && f.face.embeddable then
                    Some (slot, S.obfuscate ~key f.bytes)
                  else None)
                faces)
            slots
        in
        (name, key, Lfm_office.Fonts.regular fonts name, chosen))
      families
  in
  (* Every face deflated in one call, at the fastest level: fonts gain little from slower ones, and
     deflating them is most of a build. *)
  let inputs = List.concat_map (fun (_, _, _, c) -> List.map snd c) picked in
  let packed =
    match Lfm_native.Deflate.compress ~level:1 inputs with
    | Ok out when List.length out = List.length inputs -> Some out
    | _ -> None
  in
  let rest = ref (Option.value packed ~default:[]) in
  List.map
    (fun (name, key, regular, chosen) ->
      let slots =
        match packed with
        | None -> []
        | Some _ ->
            List.map
              (fun (slot, raw) ->
                match !rest with
                | (data, crc) :: more ->
                    rest := more;
                    (slot, { data; crc; size = String.length raw })
                | [] -> assert false)
              chosen
      in
      {
        name;
        key;
        regular;
        serif = (match regular with Some f -> f.serif | None -> false);
        slots;
      })
    picked

(* ── Theme linking: every explicit value kept, the theme's names beside it ── *)

type look = {
  t : T.t;
  m : T.metrics;
  ink : string;
  muted : string;
  accent : string;
  tint : string;
  tint_linked : bool;  (** the tint is the accent's tenth: an accent was given *)
}

(* The ink first: without an accent the accent is the ink, and ink stays text1. *)
let theme_color l hex =
  if hex = l.ink then Some "text1"
  else if hex = l.muted then Some "text2"
  else if hex = l.accent then Some "accent1"
  else None

let color_attrs l hex =
  match theme_color l hex with
  | Some n -> Printf.sprintf {|w:color="%s" w:themeColor="%s"|} hex n
  | None -> Printf.sprintf {|w:color="%s"|} hex

let color l c =
  let hex = T.hex c in
  match theme_color l hex with
  | Some n -> Printf.sprintf {|<w:color w:val="%s" w:themeColor="%s"/>|} hex n
  | None -> Printf.sprintf {|<w:color w:val="%s"/>|} hex

let border ?(space = 0) l edge pt c =
  Printf.sprintf {|<w:%s w:val="single" w:sz="%d" w:space="%d" %s/>|} edge (eighths pt) space
    (color_attrs l (T.hex c))

let none edges =
  String.concat "" (List.map (fun e -> Printf.sprintf {|<w:%s w:val="nil"/>|} e) edges)

let fill l c =
  let hex = T.hex c in
  if l.tint_linked && hex = l.tint then
    Printf.sprintf
      {|<w:shd w:val="clear" w:color="auto" w:fill="%s" w:themeFill="accent1" w:themeFillTint="1A"/>|}
      hex
  else Printf.sprintf {|<w:shd w:val="clear" w:color="auto" w:fill="%s"/>|} hex

let font_theme l f =
  if f = l.t.heading && l.t.heading <> l.t.text then
    {| w:asciiTheme="majorHAnsi" w:hAnsiTheme="majorHAnsi"|}
  else if f = l.t.text || f = l.t.heading then
    {| w:asciiTheme="minorHAnsi" w:hAnsiTheme="minorHAnsi"|}
  else ""

let fonts l f =
  let f' = esc f in
  Printf.sprintf {|<w:rFonts w:ascii="%s" w:hAnsi="%s" w:eastAsia="%s" w:cs="%s"%s/>|} f' f' f' f'
    (font_theme l f)

let marker_fonts l f =
  let f' = esc f in
  Printf.sprintf {|<w:rFonts w:ascii="%s" w:hAnsi="%s" w:cs="%s"%s/>|} f' f' f' (font_theme l f)

let sz pt = Printf.sprintf {|<w:sz w:val="%d"/><w:szCs w:val="%d"/>|} (half_pt pt) (half_pt pt)

(* ── The body ── *)

type w = {
  l : look;
  face : S.face option;  (** the text family's regular face *)
  family : string;
  pictures : (string, Lfm_office.Images.picture) Hashtbl.t;
  body : Buffer.t;
  mutable rels : string list;  (** newest first, from rId10 *)
  mutable nrels : int;
  mutable media : (string * string) list;
  images : (string, string) Hashtbl.t;  (** src → relationship id *)
  mutable nums : string list;  (** newest first *)
  mutable nnums : int;
  mutable drawn : int;
}

let add w s = Buffer.add_string w.body s

let rel w kind target outside =
  let id = Printf.sprintf "rId%d" (10 + w.nrels) in
  w.nrels <- w.nrels + 1;
  w.rels <-
    Printf.sprintf {|<Relationship Id="%s" Type="%s%s" Target="%s"%s/>|} id rel_ns kind (esc target)
      (if outside then {| TargetMode="External"|} else "")
    :: w.rels;
  id

let runs w (ins : M.inline list) =
  List.iter
    (fun (i : M.inline) ->
      if i.break then add w "<w:r><w:br/></w:r>";
      if i.text <> "" then begin
        let rpr =
          (if i.bold then "<w:b/>" else "")
          ^ (if i.italic then "<w:i/>" else "")
          ^ if i.fill then {|<w:highlight w:val="yellow"/>|} else ""
        in
        match i.link with
        | Some url ->
            let id = rel w "hyperlink" url true in
            add w
              (Printf.sprintf
                 {|<w:hyperlink r:id="%s"><w:r><w:rPr><w:rStyle w:val="Hyperlink"/>%s</w:rPr><w:t xml:space="preserve">%s</w:t></w:r></w:hyperlink>|}
                 id rpr (esc i.text))
        | None ->
            add w "<w:r>";
            if rpr <> "" then add w ("<w:rPr>" ^ rpr ^ "</w:rPr>");
            add w {|<w:t xml:space="preserve">|};
            add_esc w.body i.text;
            add w "</w:t></w:r>"
      end)
    ins

(* pPr children in schema order: pStyle, numPr, jc. *)
let para w ?(num = "") ?jc style ins =
  add w (Printf.sprintf {|<w:p><w:pPr><w:pStyle w:val="%s"/>%s|} style num);
  (match jc with Some j -> add w (Printf.sprintf {|<w:jc w:val="%s"/>|} j) | None -> ());
  add w "</w:pPr>";
  runs w ins;
  add w "</w:p>"

let centered (b : M.block) = if b.center then Some "center" else None
let spacer w = add w {|<w:p><w:pPr><w:pStyle w:val="Spacer"/></w:pPr></w:p>|}

let list w ordered (items : M.item list) =
  let num =
    if ordered then begin
      let n = w.nnums + 1 in
      w.nnums <- n;
      w.nums <-
        Printf.sprintf
          {|<w:num w:numId="%d"><w:abstractNumId w:val="2"/><w:lvlOverride w:ilvl="0"><w:startOverride w:val="1"/></w:lvlOverride></w:num>|}
          n
        :: w.nums;
      n
    end
    else 1
  in
  List.iter
    (fun (it : M.item) ->
      let n = if it.check && it.checked then 3 else if it.check then 2 else num in
      para w "ListParagraph" it.inlines
        ~num:
          (Printf.sprintf {|<w:numPr><w:ilvl w:val="%d"/><w:numId w:val="%d"/></w:numPr>|} it.level
             n))
    items

let grid w width shares =
  let total = List.fold_left ( +. ) 0. shares in
  let cols = List.map (fun s -> twips (width *. s /. total)) shares in
  add w "<w:tblGrid>";
  List.iter (fun c -> add w (Printf.sprintf {|<w:gridCol w:w="%d"/>|} c)) cols;
  add w "</w:tblGrid>";
  cols

let look_none =
  {|<w:tblLook w:val="0000" w:firstRow="0" w:lastRow="0" w:firstColumn="0" w:lastColumn="0" w:noHBand="1" w:noVBand="1"/>|}

let table w (t : M.table) width =
  let l = w.l and th = w.l.t in
  let aligns = Array.of_list (M.aligns t) in
  let borders =
    match th.table with
    | "booktabs" ->
        border l "top" 1. th.ink ^ none [ "left" ] ^ border l "bottom" 1. th.ink
        ^ none [ "right"; "insideH"; "insideV" ]
    | "grid" ->
        String.concat ""
          (List.map
             (fun e -> border l e 0.5 th.stroke)
             [ "top"; "left"; "bottom"; "right"; "insideH"; "insideV" ])
    | _ ->
        none [ "top"; "left" ]
        ^ border l "bottom" 0.5 th.stroke ^ none [ "right" ] ^ border l "insideH" 0.5 th.stroke
        ^ none [ "insideV" ]
  in
  add w
    (Printf.sprintf
       {|<w:tbl><w:tblPr><w:tblW w:w="%d" w:type="dxa"/><w:tblBorders>%s</w:tblBorders><w:tblLayout w:type="fixed"/><w:tblCellMar><w:left w:w="%d" w:type="dxa"/><w:right w:w="%d" w:type="dxa"/></w:tblCellMar><w:tblLook w:val="04A0" w:firstRow="1" w:lastRow="0" w:firstColumn="0" w:lastColumn="0" w:noHBand="1" w:noVBand="1"/></w:tblPr>|}
       (twips width) borders (twips 1.5) (twips 1.5));
  let cols = Array.of_list (grid w width (M.widths t)) in
  let row cells ~head ~total =
    add w
      (if head then "<w:tr><w:trPr><w:cantSplit/><w:tblHeader/></w:trPr>"
       else "<w:tr><w:trPr><w:cantSplit/></w:trPr>");
    let cells = Array.of_list cells in
    Array.iteri
      (fun i col ->
        let ins = if i < Array.length cells then cells.(i) else [] in
        let extra =
          if head && th.table = "grid" then fill l th.tint
          else if head then "<w:tcBorders>" ^ border l "bottom" 0.75 th.ink ^ "</w:tcBorders>"
          else if total then "<w:tcBorders>" ^ border l "top" 0.75 th.ink ^ "</w:tcBorders>"
          else ""
        in
        add w (Printf.sprintf {|<w:tc><w:tcPr><w:tcW w:w="%d" w:type="dxa"/>%s</w:tcPr>|} col extra);
        let jc =
          if Array.length aligns = 0 then None
          else
            match aligns.(min i (Array.length aligns - 1)) with
            | M.Left -> None
            | Center -> Some "center"
            | Right -> Some "right"
        in
        para w ?jc
          (if head then "TableHeading" else if M.numeric t i then "TableFigures" else "TableText")
          ins;
        add w "</w:tc>")
      cols;
    add w "</w:tr>"
  in
  row t.head ~head:true ~total:false;
  List.iter
    (fun r ->
      (* A body row starting in bold is a total. *)
      let total = match r with ((i : M.inline) :: _) :: _ -> i.bold | _ -> false in
      row r ~head:false ~total)
    t.rows;
  add w "</w:tbl>";
  spacer w

let layout_table w width shares =
  add w
    (Printf.sprintf
       {|<w:tbl><w:tblPr><w:tblW w:w="%d" w:type="dxa"/><w:tblBorders>%s</w:tblBorders><w:tblLayout w:type="fixed"/><w:tblCellMar><w:left w:w="0" w:type="dxa"/><w:right w:w="0" w:type="dxa"/></w:tblCellMar>%s</w:tblPr>|}
       (twips width)
       (none [ "top"; "left"; "bottom"; "right"; "insideH"; "insideV" ])
       look_none);
  grid w width shares

let gutter = 8.

let image w (f : M.figure) width center =
  match Hashtbl.find_opt w.pictures f.src with
  | None -> ()
  | Some p when p.px <= 0 || p.py <= 0 -> ()
  | Some p ->
      let id =
        match Hashtbl.find_opt w.images f.src with
        | Some id -> id
        | None ->
            let name = Printf.sprintf "media/image%d.%s" (List.length w.media + 1) p.ext in
            w.media <- ("word/" ^ name, p.bytes) :: w.media;
            let id = rel w "image" name false in
            Hashtbl.replace w.images f.src id;
            id
      in
      let wmm, hmm = Lfm_office.Images.size_mm f.size p ~width in
      w.drawn <- w.drawn + 1;
      let n = w.drawn and alt = esc f.alt and cx = emu wmm and cy = emu hmm in
      add w
        (Printf.sprintf
           {|<w:p><w:pPr><w:pStyle w:val="Picture"/>%s</w:pPr><w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="%d" cy="%d"/><wp:docPr id="%d" name="Picture %d" descr="%s"/><wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect="1"/></wp:cNvGraphicFramePr><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="%d" name="Picture %d" descr="%s"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="%s"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="%d" cy="%d"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>|}
           (if center then {|<w:jc w:val="center"/>|} else "")
           cx cy n n alt n n alt id cx cy)

let first_char s =
  if s = "" then None
  else
    let d = String.get_utf_8_uchar s 0 in
    if Uchar.utf_decode_is_valid d then
      Some (Uchar.utf_decode_uchar d, String.sub s 0 (Uchar.utf_decode_length d))
    else None

let ornament w width =
  let l = w.l in
  match (first_char l.t.ornament, w.face) with
  | Some (u, g), Some face when S.covers face u ->
      add w {|<w:p><w:pPr><w:pStyle w:val="Ornament"/></w:pPr><w:r><w:t>|};
      add_esc w.body g;
      add w "</w:t></w:r></w:p>"
  | _ ->
      (* A short rule where the text face does not draw the glyph. *)
      let side = twips ((width -. 24.) /. 2.) in
      add w
        (Printf.sprintf
           {|<w:p><w:pPr><w:pStyle w:val="Ornament"/><w:pBdr>%s</w:pBdr><w:spacing w:after="%d"/><w:ind w:left="%d" w:right="%d"/></w:pPr></w:p>|}
           (border ~space:1 l "bottom" 0.75 l.t.accent)
           (pt_twips (3. *. l.m.unit))
           side side);
      spacer w

let is_table_like (b : M.block) = match b.kind with Table _ | Columns _ -> true | _ -> false

let rec blocks w (bs : M.block list) width ~in_cell =
  let prev_para = ref false in
  List.iter
    (fun (b : M.block) ->
      let jc = centered b in
      (match b.kind with
      | Title ins -> para w ?jc "Title" ins
      | Subtitle ins -> para w ?jc "Subtitle" ins
      | Heading (n, ins) -> para w ?jc (Printf.sprintf "Heading%d" n) ins
      | Para ins ->
          let style =
            if in_cell then "TableText"
            else if w.l.t.indent && !prev_para then "BodyTextFirstIndent"
            else "Normal"
          in
          para w ?jc style ins
      | List { ordered; items } -> list w ordered items
      | Table t -> table w t width
      | Image f -> image w f width b.center
      | Page_break -> add w {|<w:p><w:r><w:br w:type="page"/></w:r></w:p>|}
      | Ornament -> ornament w width
      | Box children -> box w children width
      | Columns { cols; widths } -> columns w cols widths width
      | Form fields -> form w fields width
      | Signature fields -> signature w fields width);
      prev_para := match b.kind with Para _ -> true | _ -> false)
    bs

(* A note: one cell with the accent rule on its left and the tint behind it, so lists and tables
   inside stay inside in every app. A heading in it is a Quote paragraph, as the print sets it. *)
and box w children width =
  let l = w.l in
  let inner = width -. (2. *. 3.5) -. 3.5 in
  add w
    (Printf.sprintf
       {|<w:tbl><w:tblPr><w:tblW w:w="%d" w:type="dxa"/><w:tblBorders>%s%s%s</w:tblBorders><w:tblLayout w:type="fixed"/><w:tblCellMar><w:top w:w="%d" w:type="dxa"/><w:left w:w="%d" w:type="dxa"/><w:bottom w:w="%d" w:type="dxa"/><w:right w:w="%d" w:type="dxa"/></w:tblCellMar>%s</w:tblPr><w:tblGrid><w:gridCol w:w="%d"/></w:tblGrid><w:tr><w:tc><w:tcPr><w:tcW w:w="%d" w:type="dxa"/>%s</w:tcPr>|}
       (twips width) (none [ "top" ]) (border l "left" 2.25 l.t.accent)
       (none [ "bottom"; "right"; "insideH"; "insideV" ])
       (pt_twips l.m.unit) (twips 3.5) (pt_twips l.m.unit) (twips 3.5) look_none (twips width)
       (twips width) (fill l l.t.tint));
  List.iter
    (fun (c : M.block) ->
      match c.kind with
      | Para ins | Heading (_, ins) -> para w "Quote" ins
      | _ -> blocks w [ c ] inner ~in_cell:true)
    children;
  (match List.rev children with
  | [] -> add w {|<w:p><w:pPr><w:pStyle w:val="Quote"/></w:pPr></w:p>|}
  | last :: _ when is_table_like last ->
      add w {|<w:p><w:pPr><w:pStyle w:val="Quote"/></w:pPr></w:p>|}
  | _ -> ());
  add w "</w:tc></w:tr></w:tbl>";
  spacer w

(* Columns are a borderless table; the gutter is the right margin of every cell but the last, and
   only those cells lose it from their width. *)
and columns w cols widths width =
  let tw = Array.of_list (layout_table w width widths) in
  let n = List.length cols in
  add w "<w:tr>";
  List.iteri
    (fun i (c : M.block list) ->
      let last = i = n - 1 in
      let pad =
        if last then ""
        else Printf.sprintf {|<w:tcMar><w:right w:w="%d" w:type="dxa"/></w:tcMar>|} (twips gutter)
      in
      let col = if i < Array.length tw then tw.(i) else 0 in
      add w (Printf.sprintf {|<w:tc><w:tcPr><w:tcW w:w="%d" w:type="dxa"/>%s</w:tcPr>|} col pad);
      let inner = mm_of_twips col -. if last then 0. else gutter in
      if c = [] then add w "<w:p/>";
      blocks w c inner ~in_cell:false;
      (match List.rev c with last :: _ when is_table_like last -> add w "<w:p/>" | _ -> ());
      add w "</w:tc>")
    cols;
  add w "</w:tr></w:tbl>";
  spacer w

and form w fields width =
  let cols = Array.of_list (layout_table w width [ 0.34; 0.66 ]) in
  List.iter
    (fun (f : M.field) ->
      add w "<w:tr><w:trPr><w:cantSplit/></w:trPr>";
      add w
        (Printf.sprintf
           {|<w:tc><w:tcPr><w:tcW w:w="%d" w:type="dxa"/><w:vAlign w:val="bottom"/></w:tcPr>|}
           cols.(0));
      para w "FormLabel" f.label;
      add w
        (Printf.sprintf
           {|</w:tc><w:tc><w:tcPr><w:tcW w:w="%d" w:type="dxa"/><w:tcBorders>%s</w:tcBorders><w:vAlign w:val="bottom"/></w:tcPr>|}
           cols.(1)
           (border w.l "bottom" 0.5 w.l.t.muted));
      para w "FormValue" f.value;
      add w "</w:tc></w:tr>")
    fields;
  add w "</w:tbl>";
  spacer w

and signature w fields width =
  let n = List.length fields in
  let shares = List.concat (List.init n (fun i -> if i = 0 then [ 1. ] else [ 0.12; 1. ])) in
  let cols = layout_table w width shares in
  let fields = Array.of_list fields in
  add w "<w:tr><w:trPr><w:cantSplit/></w:trPr>";
  List.iteri
    (fun i col ->
      if i mod 2 = 1 then
        add w
          (Printf.sprintf
             {|<w:tc><w:tcPr><w:tcW w:w="%d" w:type="dxa"/></w:tcPr><w:p><w:pPr><w:pStyle w:val="Signature"/></w:pPr></w:p></w:tc>|}
             col)
      else begin
        (* Room to sign, the line, then who signs. *)
        add w
          (Printf.sprintf
             {|<w:tc><w:tcPr><w:tcW w:w="%d" w:type="dxa"/></w:tcPr><w:p><w:pPr><w:pStyle w:val="SignatureLine"/></w:pPr></w:p>|}
             col);
        para w "Signature" fields.(i / 2).label;
        add w "</w:tc>"
      end)
    cols;
  add w "</w:tr></w:tbl>";
  spacer w

(* ── Headers and footers ── *)

(* The first ==field== of a header or footer text: (before, field, after). *)
let field_mark s =
  let n = String.length s in
  let rec from i =
    match String.index_from_opt s i '=' with
    | None -> None
    | Some j when j + 1 < n && s.[j + 1] = '=' ->
        let rec body k = if k < n && s.[k] <> '=' && s.[k] <> '\n' then body (k + 1) else k in
        let k = body (j + 2) in
        if k > j + 2 && k + 1 < n && s.[k] = '=' && s.[k + 1] = '=' then
          Some (String.sub s 0 j, String.sub s (j + 2) (k - j - 2), String.sub s (k + 2) (n - k - 2))
        else from (j + 1)
    | Some j -> from (j + 1)
  in
  from 0

let rec field_runs b s pages =
  match field_mark s with
  | Some (before, f, after) ->
      field_runs b before pages;
      Printf.bprintf b
        {|<w:r><w:rPr><w:highlight w:val="yellow"/></w:rPr><w:t xml:space="preserve">%s</w:t></w:r>|}
        (esc f);
      field_runs b after pages
  | None ->
      let text t =
        if t <> "" then Printf.bprintf b {|<w:r><w:t xml:space="preserve">%s</w:t></w:r>|} (esc t)
      in
      let field instr cached =
        Printf.bprintf b
          {|<w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> %s </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>%s</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>|}
          instr cached
      in
      let rec go s =
        match String.index_opt s '{' with
        | None -> text s
        | Some i ->
            text (String.sub s 0 i);
            let rest = String.sub s i (String.length s - i) in
            if String.starts_with ~prefix:"{page}" rest then (
              field "PAGE" "1";
              go (String.sub rest 6 (String.length rest - 6)))
            else if String.starts_with ~prefix:"{pages}" rest then (
              field "NUMPAGES" (string_of_int (max pages 1));
              go (String.sub rest 7 (String.length rest - 7)))
            else (
              Buffer.add_string b "<w:r><w:t>{</w:t></w:r>";
              go (String.sub rest 1 (String.length rest - 1)))
      in
      go s

let hdr_ftr ~root ~style text pages =
  let b = Buffer.create 512 in
  Printf.bprintf b {|%s<w:%s %s><w:p><w:pPr><w:pStyle w:val="%s"/></w:pPr>|} decl root ns_w style;
  field_runs b text pages;
  Printf.bprintf b "</w:p></w:%s>" root;
  Buffer.contents b

(* ── Styles ── *)

let styles l lang =
  let m = l.m and t = l.t in
  let b = Buffer.create 8192 in
  let sp before after line =
    Printf.sprintf {|<w:spacing w:before="%d" w:after="%d" w:line="%d" w:lineRule="atLeast"/>|}
      (pt_twips before) (pt_twips after) (pt_twips line)
  in
  let body = m.line and u = m.unit in
  let head size = m.head_line *. size in
  let after = if t.indent then 0. else 2. *. u in
  let head_color = if t.heading_accent then t.accent else t.ink in
  let bold = if t.heading_bold then "<w:b/><w:bCs/>" else "" in
  Printf.bprintf b
    {|<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" xmlns:w14="http://schemas.microsoft.com/office/word/2010/wordml" mc:Ignorable="w14"><w:docDefaults><w:rPrDefault><w:rPr>%s%s<w:kern w:val="16"/>%s<w:lang w:val="%s"/><w14:ligatures w14:val="standard"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr>%s</w:pPr></w:pPrDefault></w:docDefaults>|}
    (fonts l t.text) (color l t.ink) (sz t.base) (esc lang) (sp 0. after body);
  (* Only the styles a buyer picks show in the quick-style gallery. *)
  let style ?(kind = "paragraph") ?(based = "") ?(next = "") ?(quick = false) id name ppr rpr =
    Printf.bprintf b {|<w:style w:type="%s"%s w:styleId="%s"><w:name w:val="%s"/>|} kind
      (if id = "Normal" then {| w:default="1"|} else "")
      id name;
    if based <> "" then Printf.bprintf b {|<w:basedOn w:val="%s"/>|} based;
    if next <> "" then Printf.bprintf b {|<w:next w:val="%s"/>|} next;
    if quick then Buffer.add_string b "<w:qFormat/>";
    if ppr <> "" then Printf.bprintf b "<w:pPr>%s</w:pPr>" ppr;
    if rpr <> "" then Printf.bprintf b "<w:rPr>%s</w:rPr>" rpr;
    Buffer.add_string b "</w:style>"
  in
  let small = m.small +. 0.5 in
  style ~quick:true "Normal" "Normal" "<w:widowControl/>" "";
  style ~based:"Normal" ~next:"BodyTextFirstIndent" "BodyTextFirstIndent" "Body Text First Indent"
    (Printf.sprintf {|<w:ind w:firstLine="%d"/>|} (pt_twips (t.base *. 1.2)))
    "";
  let title_color = if t.heading_accent || t.accent <> t.ink then t.accent else t.ink in
  style ~quick:true ~based:"Normal" ~next:"Normal" "Title" "Title"
    ("<w:keepNext/><w:keepLines/>" ^ sp 0. (3. *. u) (head m.title))
    (fonts l t.heading ^ bold ^ color l title_color ^ sz m.title);
  style ~quick:true ~based:"Normal" ~next:"Normal" "Subtitle" "Subtitle"
    ("<w:keepNext/>" ^ sp 0. (6. *. u) (head m.h2))
    (color l t.muted ^ sz m.h2);
  List.iteri
    (fun i (size, before, aft) ->
      let italic = if i = 2 && not t.heading_bold then "<w:i/><w:iCs/>" else "" in
      style ~quick:true ~based:"Normal" ~next:"Normal"
        (Printf.sprintf "Heading%d" (i + 1))
        (Printf.sprintf "heading %d" (i + 1))
        (Printf.sprintf {|<w:keepNext/><w:keepLines/>%s<w:outlineLvl w:val="%d"/>|}
           (sp before aft (head size))
           i)
        (fonts l t.heading ^ bold ^ italic ^ color l head_color ^ sz size))
    [ (m.h1, 6. *. u, 2. *. u); (m.h2, 5. *. u, 1.5 *. u); (m.h3, 4. *. u, u) ];
  style ~quick:true ~based:"Normal" "ListParagraph" "List Paragraph"
    (sp 0. u body ^ "<w:contextualSpacing/>")
    "";
  style ~quick:true ~based:"Normal" "Quote" "Quote" (sp 0. u body) "";
  style ~based:"Normal" "TableText" "Table Text" (sp u u body) "";
  (* Figures share one width in a column of numbers, so they line up. Only there: a face's tabular
     set may widen more than its figures (Lora's bold widens the space). *)
  style ~based:"TableText" "TableFigures" "Table Figures" "" {|<w14:numSpacing w14:val="tabular"/>|};
  style ~based:"TableText" "TableHeading" "Table Heading" "<w:keepNext/>"
    (fonts l t.heading ^ "<w:b/><w:bCs/>" ^ sz small);
  style ~based:"Normal" "FormLabel" "Form Label"
    (sp (2. *. u) (u /. 2.) body)
    (color l t.muted ^ sz small);
  style ~based:"Normal" "FormValue" "Form Value" (sp (2. *. u) (u /. 2.) body) "";
  style ~based:"Normal" "Signature" "Signature" (sp u 0. body) (color l t.muted ^ sz small);
  style ~based:"Normal" "SignatureLine" "Signature Line"
    ("<w:keepNext/><w:pBdr>" ^ border l "bottom" 0.5 t.ink ^ "</w:pBdr>" ^ sp (10. *. u) 0. body)
    "";
  style ~based:"Normal" "Spacer" "Spacer"
    {|<w:spacing w:before="0" w:after="0" w:line="120" w:lineRule="exact"/>|}
    {|<w:sz w:val="12"/><w:szCs w:val="12"/>|};
  style ~based:"Normal" "Picture" "Picture" (sp u (2. *. u) 1.) "";
  style ~based:"Normal" "Ornament" "Ornament"
    (sp (3. *. u) (3. *. u) body ^ {|<w:jc w:val="center"/>|})
    (color l t.accent);
  style ~based:"Normal" "Header" "header" (sp 0. 0. (m.small *. 1.3)) (color l t.muted ^ sz m.small);
  style ~based:"Normal" "Footer" "footer"
    (sp 0. 0. (m.small *. 1.3) ^ {|<w:jc w:val="right"/>|})
    (color l t.muted ^ sz m.small);
  style ~kind:"character" "Hyperlink" "Hyperlink" "" (color l t.accent ^ {|<w:u w:val="single"/>|});
  Buffer.add_string b
    {|<w:style w:type="table" w:default="1" w:styleId="TableNormal"><w:name w:val="Normal Table"/><w:tblPr><w:tblInd w:w="0" w:type="dxa"/><w:tblCellMar><w:top w:w="0" w:type="dxa"/><w:left w:w="108" w:type="dxa"/><w:bottom w:w="0" w:type="dxa"/><w:right w:w="108" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style></w:styles>|};
  Buffer.contents b

(* ── Numbering ── *)

(* The first mark the face draws, else the last one listed. *)
let glyph face marks =
  let covered u = match face with Some f -> S.covers f (Uchar.of_int u) | None -> false in
  let rec go = function
    | [ last ] -> last
    | u :: rest -> if covered u then u else go rest
    | [] -> Char.code '-'
  in
  let u = go marks in
  let b = Buffer.create 4 in
  Buffer.add_utf_8_uchar b (Uchar.of_int u);
  Buffer.contents b

let checkboxes face family =
  match face with
  | Some f when S.covers f (Uchar.of_int 0x2610) && S.covers f (Uchar.of_int 0x2612) ->
      ("\u{2610}", "\u{2612}", family)
  | _ ->
      (* Arial's WGL4 set has them; LibreOffice maps Arial to Liberation Sans. *)
      ("\u{25A1}", "\u{25A0}", "Arial")

let numbering w =
  let l = w.l in
  let bullets =
    [|
      glyph w.face [ 0x2022; 0x2D ];
      glyph w.face [ 0x2013; 0x2D ];
      glyph w.face [ 0x25E6; 0xB7; 0x2D ];
    |]
  in
  let open_box, done_box, box_font = checkboxes w.face w.family in
  let b = Buffer.create 4096 in
  Buffer.add_string b
    {|<w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">|};
  (* Word draws a marker in its own default font unless the level names one. *)
  let level i fmt text font colored =
    Printf.bprintf b
      {|<w:lvl w:ilvl="%d"><w:start w:val="1"/><w:numFmt w:val="%s"/><w:lvlText w:val="%s"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="%d" w:hanging="%d"/></w:pPr><w:rPr>%s%s</w:rPr></w:lvl>|}
      i fmt (esc text)
      (twips (float_of_int (5 + (5 * i))))
      (twips 5.) (marker_fonts l font)
      (if colored then color l l.t.accent else "")
  in
  let abstract id each =
    Printf.bprintf b
      {|<w:abstractNum w:abstractNumId="%d"><w:multiLevelType w:val="hybridMultilevel"/>|} id;
    for i = 0 to 2 do
      each i
    done;
    Buffer.add_string b "</w:abstractNum>"
  in
  abstract 0 (fun i -> level i "bullet" bullets.(i) l.t.text true);
  abstract 1 (fun i -> level i "bullet" open_box box_font false);
  abstract 2 (fun i ->
      level i
        [| "decimal"; "lowerLetter"; "lowerRoman" |].(i)
        [| "%1."; "%2."; "%3." |].(i)
        l.t.text false);
  abstract 3 (fun i -> level i "bullet" done_box box_font false);
  Buffer.add_string b
    {|<w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num><w:num w:numId="2"><w:abstractNumId w:val="1"/></w:num><w:num w:numId="3"><w:abstractNumId w:val="3"/></w:num>|};
  List.iter (Buffer.add_string b) (List.rev w.nums);
  Buffer.add_string b "</w:numbering>";
  Buffer.contents b

(* ── Settings and fonts ── *)

let separators lang =
  let base =
    match String.index_opt lang '-' with
    | Some i -> String.lowercase_ascii (String.sub lang 0 i)
    | None -> String.lowercase_ascii lang
  in
  match base with
  | "de" | "fr" | "es" | "it" | "pt" | "nl" | "da" | "nb" | "sv" | "fi" | "pl" | "cs" | "ru" | "tr"
    ->
      (",", ";")
  | _ -> (".", ",")

let settings ~embed lang =
  let decimal, list = separators lang in
  let compat name v =
    Printf.sprintf
      {|<w:compatSetting w:name="%s" w:uri="http://schemas.microsoft.com/office/word" w:val="%s"/>|}
      name v
  in
  String.concat ""
    [
      {|<w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:zoom w:percent="100"/>|};
      (if embed then "<w:embedTrueTypeFonts/>" else "");
      {|<w:defaultTabStop w:val="720"/><w:characterSpacingControl w:val="doNotCompress"/><w:compat>|};
      compat "compatibilityMode" "15";
      compat "overrideTableStyleFontSizeAndJustification" "1";
      compat "enableOpenTypeFeatures" "1";
      compat "doNotFlipMirrorIndents" "1";
      Printf.sprintf
        {|</w:compat><w:themeFontLang w:val="%s"/><w:decimalSymbol w:val="%s"/><w:listSeparator w:val="%s"/></w:settings>|}
        (esc lang) decimal list;
    ]

(* The font table, its relationships and the font parts, numbered across families from 1. *)
let font_table (embedded : embedded) families =
  let table = Buffer.create 1024 and rels = Buffer.create 512 in
  Printf.bprintf table "<w:fonts %s>" ns_w;
  let n = ref 0 and parts = ref [] in
  List.iter
    (fun name ->
      let fam = List.find_opt (fun (f : family) -> f.name = name) embedded in
      let serif = match fam with Some f -> f.serif | None -> false in
      Printf.bprintf table
        {|<w:font w:name="%s"><w:charset w:val="00"/><w:family w:val="%s"/><w:pitch w:val="variable"/>|}
        (esc name)
        (if serif then "roman" else "swiss");
      (match fam with
      | None -> ()
      | Some f ->
          List.iter
            (fun slot ->
              match List.assoc_opt slot f.slots with
              | None -> ()
              | Some part ->
                  incr n;
                  let target = Printf.sprintf "fonts/font%d.odttf" !n in
                  parts := ("word/" ^ target, part) :: !parts;
                  Printf.bprintf rels {|<Relationship Id="rIdF%d" Type="%sfont" Target="%s"/>|} !n
                    rel_ns target;
                  Printf.bprintf table {|<w:embed%s r:id="rIdF%d" w:fontKey="%s"/>|}
                    (S.slot_name slot) !n f.key)
            slots);
      Buffer.add_string table "</w:font>")
    families;
  Buffer.add_string table "</w:fonts>";
  (Buffer.contents table, Buffer.contents rels, List.rev !parts)

(* ── The package ── *)

let ct_main = "application/vnd.openxmlformats-officedocument.wordprocessingml."
let created = "2026-01-01T00:00:00Z"

let write ~(metrics : T.metrics) ~(embedded : embedded) ~pictures ~product ~seller (d : Source.t) =
  let t = metrics.theme in
  let l =
    {
      t;
      m = metrics;
      ink = T.hex t.ink;
      muted = T.hex t.muted;
      accent = T.hex t.accent;
      tint = T.hex t.tint;
      tint_linked = T.hex t.tint = T.hex (T.tint t.accent 0.9);
    }
  in
  let face =
    match List.find_opt (fun (f : family) -> f.name = t.text) embedded with
    | Some f -> f.regular
    | None -> None
  in
  let w =
    {
      l;
      face;
      family = t.text;
      pictures;
      body = Buffer.create 16384;
      rels = [];
      nrels = 0;
      media = [];
      images = Hashtbl.create 8;
      nums = [];
      nnums = 3;
      drawn = 0;
    }
  in
  blocks w d.blocks metrics.text_width ~in_cell:false;
  (* The section: headers and footers, the paper, the margins. *)
  let extra = ref [] and refs = Buffer.create 256 in
  let part kind name root style text =
    if text <> "" then begin
      extra := ("word/" ^ name ^ ".xml", hdr_ftr ~root ~style text d.pages) :: !extra;
      let what = if root = "hdr" then "header" else "footer" in
      let id = rel w what (name ^ ".xml") false in
      Printf.bprintf refs {|<w:%sReference w:type="%s" r:id="%s"/>|} what kind id
    end
  in
  let footer = Source.footer_text d in
  part "default" "header1" "hdr" "Header" d.header;
  part "default" "footer1" "ftr" "Footer" footer;
  let title_pg = d.cover && (d.header <> "" || footer <> "") in
  if title_pg then begin
    part "first" "header2" "hdr" "Header" " ";
    part "first" "footer2" "ftr" "Footer" " "
  end;
  let paper = metrics.paper in
  Printf.bprintf w.body
    {|<w:sectPr>%s<w:pgSz w:w="%d" w:h="%d"/><w:pgMar w:top="%d" w:right="%d" w:bottom="%d" w:left="%d" w:header="%d" w:footer="%d" w:gutter="0"/>%s</w:sectPr>|}
    (Buffer.contents refs) paper.width_tw paper.height_tw (twips metrics.top) (twips metrics.margin)
    (twips metrics.bottom) (twips metrics.margin) (twips metrics.header) (twips metrics.header)
    (if title_pg then "<w:titlePg/>" else "");
  let families = T.families t in
  let fonts_xml, font_rels, font_parts = font_table embedded families in
  let embed = font_parts <> [] in
  let overrides =
    List.map
      (fun (n, ct) -> Printf.sprintf {|<Override PartName="%s" ContentType="%s"/>|} n ct)
      ([
         ("/word/document.xml", ct_main ^ "document.main+xml");
         ("/word/styles.xml", ct_main ^ "styles+xml");
         ("/word/settings.xml", ct_main ^ "settings+xml");
         ("/word/fontTable.xml", ct_main ^ "fontTable+xml");
         ("/word/numbering.xml", ct_main ^ "numbering+xml");
         ("/docProps/core.xml", "application/vnd.openxmlformats-package.core-properties+xml");
         ( "/docProps/app.xml",
           "application/vnd.openxmlformats-officedocument.extended-properties+xml" );
         ("/word/theme/theme1.xml", "application/vnd.openxmlformats-officedocument.theme+xml");
       ]
      @ List.filter_map
          (fun p ->
            if List.mem_assoc ("word/" ^ p ^ ".xml") !extra then
              Some
                ( "/word/" ^ p ^ ".xml",
                  ct_main
                  ^ (if String.starts_with ~prefix:"footer" p then "footer" else "header")
                  ^ "+xml" )
            else None)
          [ "header1"; "header2"; "footer1"; "footer2" ])
  in
  let defaults =
    {|<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/><Default Extension="jpg" ContentType="image/jpeg"/>|}
    ^
    if embed then
      {|<Default Extension="odttf" ContentType="application/vnd.openxmlformats-officedocument.obfuscatedFont"/>|}
    else ""
  in
  let relationships body =
    decl ^ {|<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">|}
    ^ body ^ "</Relationships>"
  in
  let doc_rels =
    String.concat ""
      (List.mapi
         (fun i (kind, target) ->
           Printf.sprintf {|<Relationship Id="rId%d" Type="%s%s" Target="%s"/>|} (i + 1) rel_ns kind
             target)
         [
           ("styles", "styles.xml");
           ("settings", "settings.xml");
           ("fontTable", "fontTable.xml");
           ("numbering", "numbering.xml");
           ("theme", "theme/theme1.xml");
         ])
    ^ String.concat "" (List.rev w.rels)
  in
  let core =
    Printf.sprintf
      {|%s<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><dc:title>%s</dc:title><dc:subject>%s</dc:subject><dc:creator>%s</dc:creator><cp:lastModifiedBy>%s</cp:lastModifiedBy><dc:language>%s</dc:language><dcterms:created xsi:type="dcterms:W3CDTF">%s</dcterms:created><dcterms:modified xsi:type="dcterms:W3CDTF">%s</dcterms:modified></cp:coreProperties>|}
      decl (esc d.title) (esc product) (esc seller) (esc seller) (esc d.lang) created created
  in
  let parts =
    [
      ( "[Content_Types].xml",
        decl ^ {|<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">|}
        ^ defaults ^ String.concat "" overrides ^ "</Types>" );
      ( "_rels/.rels",
        relationships
          {|<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/><Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>|}
      );
      ("docProps/core.xml", core);
      ( "word/document.xml",
        decl ^ "<w:document " ^ ns_w ^ ns_d ^ "><w:body>" ^ Buffer.contents w.body
        ^ "</w:body></w:document>" );
      ("word/_rels/document.xml.rels", relationships doc_rels);
      ( "docProps/app.xml",
        Printf.sprintf
          {|%s<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties"><Template>Normal.dotm</Template><Application>lfm</Application><DocSecurity>0</DocSecurity><Company>%s</Company></Properties>|}
          decl (esc seller) );
      ("word/styles.xml", decl ^ styles l d.lang);
      ("word/numbering.xml", decl ^ numbering w);
      ("word/settings.xml", decl ^ settings ~embed d.lang);
      ("word/theme/theme1.xml", decl ^ T.drawingml t);
      ("word/fontTable.xml", decl ^ fonts_xml);
    ]
    @ (if embed then [ ("word/_rels/fontTable.xml.rels", relationships font_rels) ] else [])
    @ List.sort compare (!extra @ w.media)
  in
  let fonts =
    List.sort compare font_parts
    |> List.map (fun (name, (p : font_part)) ->
        Lfm_base.Zip.Deflated { name; data = p.data; crc = p.crc; size = p.size })
  in
  Lfm_base.Zip.pack ~deflate:Lfm_native.Deflate.compressor ~date:(2026, 1, 1)
    (List.map (fun (n, d) -> Lfm_base.Zip.File (n, d)) parts @ fonts)
