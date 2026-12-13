open Lfm_base
module M = Lfm_lang.Markdown
module T = Lfm_office.Theme
module S = Lfm_office.Sfnt
module D = Design

(* ── Units and text ── *)

(* Points in EMU, and sizes in hundredths of a point, as DrawingML counts them. *)
let e pt = Float.to_int (Float.round (pt *. 12700.))
let pts pt = Float.to_int (Float.round (pt *. 100.))
let mm_emu mm = Float.to_int (Float.round (mm *. 36000.))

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

let ns_p =
  {|xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"|}

let rel_t = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"
let ct_p = "application/vnd.openxmlformats-officedocument.presentationml."

(* A shape screen readers skip, as Office marks it. *)
let decorative =
  {|<a:extLst><a:ext uri="{C183D7F6-B498-43B3-948B-1728B52AA6E4}"><adec:decorative xmlns:adec="http://schemas.microsoft.com/office/drawing/2017/decorative" val="1"/></a:ext></a:extLst>|}

let xfrm (b : D.box) =
  Printf.sprintf {|<a:xfrm><a:off x="%d" y="%d"/><a:ext cx="%d" cy="%d"/></a:xfrm>|} (e b.x) (e b.y)
    (e b.w) (e b.h)

let sp_tree_head =
  {|<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>|}

let clr_map =
  {|<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>|}

let slide_num_field lang =
  Printf.sprintf
    {|<a:fld id="{B6F15528-21DE-4FAA-801E-634DDDAF4B2B}" type="slidenum"><a:rPr lang="%s"/><a:t>‹#›</a:t></a:fld><a:endParaRPr lang="%s"/>|}
    lang lang

let layout_index l =
  let rec go i = function [] -> 2 | x :: rest -> if x = l then i else go (i + 1) rest in
  go 1 Slide.layouts

(* ── Wording ── *)

let answer_label lang =
  let base =
    String.lowercase_ascii
      (match String.index_opt lang '-' with Some i -> String.sub lang 0 i | None -> lang)
  in
  match base with
  | "de" -> "Antwort"
  | "fr" -> "Réponse"
  | "es" -> "Respuesta"
  | "it" -> "Risposta"
  | "nl" -> "Antwoord"
  | "pt" -> "Resposta"
  | "pl" -> "Odpowiedź"
  | _ -> "Answer"

(* ── Embedded faces ── *)

type font_part = { family : string; slot : S.slot; data : string; crc : int32; size : int }

type embedded = {
  parts : font_part list;  (** in embedding order: family by family, slot by slot *)
  faces : (string * S.slot * S.face) list;  (** every face of the families *)
  unembedded : (string * string) list;
}

let slots = [ S.Regular; S.Bold; S.Italic; S.Bold_italic ]

let embed (fonts : Lfm_office.Fonts.t) ~families =
  let families =
    List.fold_left (fun acc f -> if List.mem f acc then acc else f :: acc) [] families |> List.rev
  in
  let faces = ref [] and failed = ref [] in
  let chosen =
    List.concat_map
      (fun family ->
        let of_family = Lfm_office.Fonts.of_family fonts family in
        List.filter_map
          (fun slot ->
            match
              List.find_opt (fun (f : Lfm_office.Fonts.face) -> f.face.slot = slot) of_family
            with
            | None -> None
            | Some f -> (
                faces := (family, slot, f.face) :: !faces;
                if not f.face.embeddable then None
                else
                  match Lfm_office.Eot.of_font f.bytes with
                  | Ok eot -> Some (family, slot, eot)
                  | Error why ->
                      failed := (f.file, why) :: !failed;
                      None))
          slots)
      families
  in
  (* Every face deflated in one call, at the fastest level, once for every deck of a compile. *)
  let inputs = List.map (fun (_, _, eot) -> eot) chosen in
  let parts =
    match Lfm_native.Deflate.compress ~level:1 inputs with
    | Ok out when List.length out = List.length inputs ->
        List.map2
          (fun (family, slot, eot) (data, crc) ->
            { family; slot; data; crc; size = String.length eot })
          chosen out
    | _ -> []
  in
  { parts; faces = List.rev !faces; unembedded = List.rev !failed }

let unembedded e = e.unembedded

(* The text family's regular face: the marks it draws decide bullets and checkboxes. *)
let regular_of em family =
  List.find_map (fun (f, s, x) -> if f = family && s = S.Regular then Some x else None) em.faces

(* ── Marks ── *)

let utf8 u =
  let b = Buffer.create 4 in
  Buffer.add_utf_8_uchar b (Uchar.of_int u);
  Buffer.contents b

(* The first mark the face draws, else the last one listed. *)
let glyph face marks =
  let covered u = match face with Some f -> S.covers f (Uchar.of_int u) | None -> false in
  let rec go = function
    | [ last ] -> last
    | u :: rest -> if covered u then u else go rest
    | [] -> 0x2D
  in
  utf8 (go marks)

let checkboxes face family =
  match face with
  | Some f when S.covers f (Uchar.of_int 0x2610) && S.covers f (Uchar.of_int 0x2612) ->
      ("\u{2610}", "\u{2612}", family)
  | _ ->
      (* Arial's WGL4 set has them; LibreOffice maps Arial to Liberation Sans. *)
      ("\u{25A1}", "\u{25A0}", "Arial")

(* ── The writer ── *)

type rels = { mutable rev : string list; mutable n : int }

let rel r kind ?(external_ = false) target =
  r.n <- r.n + 1;
  let id = Printf.sprintf "rId%d" r.n in
  r.rev <-
    Printf.sprintf {|<Relationship Id="%s" Type="%s%s" Target="%s"%s/>|} id rel_t kind (esc target)
      (if external_ then {| TargetMode="External"|} else "")
    :: r.rev;
  id

let relationships items =
  decl ^ {|<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">|}
  ^ String.concat "" items ^ "</Relationships>"

type w = {
  d : D.t;
  lang : string;  (** escaped *)
  pictures : (string, Lfm_office.Images.picture) Hashtbl.t;
  media : (string, string) Hashtbl.t;  (** source to part name, under ppt/ *)
  mutable media_parts : (string * string) list;
  bullets : string array;
  boxes : string * string * string;  (** open, done, font *)
  geometry : Fit.t;
  ctx : Slide_html.ctx;
}

(* How runs are set beyond their own bold and italic: a fill, a font, a dark ground, a size. *)
type look = { color : string; latin : string; dark : bool; size : float option }

let plain = { color = ""; latin = ""; dark = false; size = None }
let head_look = { plain with latin = "+mj-lt" }

let accent_head =
  {
    plain with
    color = {|<a:solidFill><a:schemeClr val="accent1"/></a:solidFill>|};
    latin = "+mj-lt";
  }

(* Runs as DrawingML: fields in Office's yellow highlight on the ink, links through [rels] (every
   part keeps its links: slides, tables and notes alike). Children in schema order: fill,
   highlight, font, link. *)
let runs w b (ins : M.inline list) (rels : rels) l =
  List.iter
    (fun (r : M.inline) ->
      if r.break then Printf.bprintf b {|<a:br><a:rPr lang="%s"/></a:br>|} w.lang;
      if r.text <> "" then begin
        Printf.bprintf b {|<a:r><a:rPr lang="%s"|} w.lang;
        Option.iter (fun s -> Printf.bprintf b {| sz="%d"|} (pts s)) l.size;
        if r.bold then Buffer.add_string b {| b="1"|};
        if r.italic then Buffer.add_string b {| i="1"|};
        Buffer.add_string b {| dirty="0">|};
        if r.fill then begin
          Buffer.add_string b
            (if l.dark || l.color <> "" then {|<a:solidFill><a:schemeClr val="tx1"/></a:solidFill>|}
             else "");
          Buffer.add_string b {|<a:highlight><a:srgbClr val="FFFF00"/></a:highlight>|}
        end
        else Buffer.add_string b l.color;
        if l.latin <> "" then Printf.bprintf b {|<a:latin typeface="%s"/>|} l.latin;
        Option.iter
          (fun target ->
            Printf.bprintf b {|<a:hlinkClick r:id="%s"/>|}
              (rel rels "hyperlink" ~external_:true target))
          r.link;
        Buffer.add_string b "</a:rPr><a:t>";
        add_esc b r.text;
        Buffer.add_string b "</a:t></a:r>"
      end)
    ins

let bold_all = List.map (fun (r : M.inline) -> { r with bold = true })

(* A paragraph: its properties and runs. *)
type para = { ppr : string; body : string }

let spacing pt = Printf.sprintf {|<a:spcBef><a:spcPts val="%d"/></a:spcBef>|} (pts pt)
let bu_accent = {|<a:buClr><a:schemeClr val="accent1"/></a:buClr>|}

(* Blocks as paragraphs, spaced as the print sets them: half a line between blocks, less between
   items, nothing above the first. [explicit] text stands in a text box, which inherits nothing
   from the master's body style: its runs carry their size and its bullets their marks. *)
let text w (bs : M.block list) size ~quiz ~explicit rels =
  let out = ref [] in
  let gap pt = spacing (if !out = [] then 0. else pt) in
  let look l = if explicit then { l with size = Some size } else l in
  let rendered ins l =
    let b = Buffer.create 256 in
    runs w b ins rels (look l);
    Buffer.contents b
  in
  let rec go (bs : M.block list) =
    List.iter
      (fun (blk : M.block) ->
        match blk.kind with
        | Para ins ->
            let ppr =
              Printf.sprintf {|<a:pPr marL="0" indent="0">%s<a:buNone/></a:pPr>|}
                (gap (size *. 0.5))
            in
            out := { ppr; body = rendered ins plain } :: !out
        | Heading (_, ins) ->
            let ppr =
              Printf.sprintf {|<a:pPr marL="0" indent="0">%s<a:buNone/></a:pPr>|}
                (gap (size *. 0.5))
            in
            let l = if w.d.theme.heading_accent then accent_head else head_look in
            out := { ppr; body = rendered (bold_all ins) l } :: !out
        | List { ordered; items } ->
            let is_quiz =
              match quiz with Some (q : M.block) -> q.line = blk.line | None -> false
            in
            let opn, dne, box_font = w.boxes in
            List.iteri
              (fun j (it : M.item) ->
                let ind = D.indent size in
                let before = if j = 0 then size *. 0.5 else size *. 0.3 in
                let clr = if explicit then bu_accent else "" in
                let marker =
                  if is_quiz then
                    clr ^ {|<a:buFont typeface="+mj-lt"/><a:buAutoNum type="alphaUcPeriod"/>|}
                  else if it.check then
                    Printf.sprintf {|%s<a:buFont typeface="%s"/><a:buChar char="%s"/>|} clr
                      (esc box_font)
                      (if it.checked then dne else opn)
                  else if ordered then
                    Printf.sprintf {|%s<a:buFont typeface="+mn-lt"/><a:buAutoNum type="%s"/>|} clr
                      (match it.level with
                      | 0 -> "arabicPeriod"
                      | 1 -> "alphaLcPeriod"
                      | _ -> "romanLcPeriod")
                  else if explicit then
                    Printf.sprintf {|%s<a:buFont typeface="+mn-lt"/><a:buChar char="%s"/>|} clr
                      (esc w.bullets.(min 2 (max 0 it.level)))
                  else ""
                in
                let ppr =
                  Printf.sprintf {|<a:pPr marL="%d" lvl="%d" indent="%d">%s%s</a:pPr>|}
                    (e (ind *. float_of_int (it.level + 1)))
                    it.level
                    (-e ind)
                    (gap before) marker
                in
                out := { ppr; body = rendered it.inlines plain } :: !out)
              items
        | Box children -> go children
        | _ -> ())
      bs
  in
  go bs;
  List.rev !out

let tx_body b body_pr ps =
  Buffer.add_string b "<p:txBody>";
  Buffer.add_string b body_pr;
  Buffer.add_string b "<a:lstStyle/>";
  if ps = [] then Buffer.add_string b {|<a:p><a:endParaRPr lang="en"/></a:p>|};
  List.iter
    (fun p ->
      Buffer.add_string b "<a:p>";
      Buffer.add_string b p.ppr;
      Buffer.add_string b p.body;
      Buffer.add_string b "</a:p>")
    ps;
  Buffer.add_string b "</p:txBody>"

(* A slide shape filling its layout's placeholder. *)
let placeholder b id name ph ps =
  Printf.bprintf b
    {|<p:sp><p:nvSpPr><p:cNvPr id="%d" name="%s"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr>%s</p:nvPr></p:nvSpPr><p:spPr/>|}
    id (esc name) ph;
  tx_body b "<a:bodyPr/>" ps;
  Buffer.add_string b "</p:sp>"

let one w ins rels l =
  let b = Buffer.create 256 in
  runs w b ins rels l;
  [ { ppr = ""; body = Buffer.contents b } ]

(* ── Tables ── *)

let cell_runs w b (ins : M.inline list) size ~head rels =
  let start = Buffer.length b in
  List.iter
    (fun (r : M.inline) ->
      if r.break then Printf.bprintf b {|<a:br><a:rPr lang="%s" sz="%d"/></a:br>|} w.lang (pts size);
      if r.text <> "" then begin
        Printf.bprintf b {|<a:r><a:rPr lang="%s" sz="%d"|} w.lang (pts size);
        if r.bold || head then Buffer.add_string b {| b="1"|};
        if r.italic then Buffer.add_string b {| i="1"|};
        Buffer.add_string b {| dirty="0"><a:solidFill><a:schemeClr val="tx1"/></a:solidFill>|};
        if r.fill then Buffer.add_string b {|<a:highlight><a:srgbClr val="FFFF00"/></a:highlight>|};
        Printf.bprintf b {|<a:latin typeface="%s"/>|} (if head then "+mj-lt" else "+mn-lt");
        Option.iter
          (fun target ->
            Printf.bprintf b {|<a:hlinkClick r:id="%s"/>|}
              (rel rels "hyperlink" ~external_:true target))
          r.link;
        Buffer.add_string b "</a:rPr><a:t>";
        add_esc b r.text;
        Buffer.add_string b "</a:t></a:r>"
      end)
    ins;
  if Buffer.length b = start then
    Printf.bprintf b {|<a:endParaRPr lang="%s" sz="%d"/>|} w.lang (pts size)

(* A table as the theme's table style draws it in documents. *)
let table w b id (t : M.table) (bx : D.box) ~rows:heights rels =
  let d = w.d in
  let nrows = 1 + List.length t.rows in
  let row_h =
    let sum = List.fold_left ( +. ) 0. heights in
    (* The print draws its rules outside the rows, PowerPoint on their edges: the rows share the
       table's measured height in the print's proportions. *)
    if List.length heights = nrows && sum > 0. then fun ri -> List.nth heights ri *. bx.h /. sum
    else fun _ -> bx.h /. float_of_int nrows
  in
  let size = d.table in
  let ws = M.widths t and al = M.aligns t in
  let th = d.theme in
  let ln edge pt color =
    if pt = 0. then Printf.sprintf {|<a:%s w="0"><a:noFill/></a:%s>|} edge edge
    else
      Printf.sprintf
        {|<a:%s w="%d" cap="flat" cmpd="sng" algn="ctr"><a:solidFill><a:srgbClr val="%s"/></a:solidFill><a:prstDash val="solid"/></a:%s>|}
        edge (e pt) (T.hex color) edge
  in
  Printf.bprintf b
    {|<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="%d" name="Table %d"/><p:cNvGraphicFramePr><a:graphicFrameLocks noGrp="1"/></p:cNvGraphicFramePr><p:nvPr/></p:nvGraphicFramePr><p:xfrm><a:off x="%d" y="%d"/><a:ext cx="%d" cy="%d"/></p:xfrm><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/table"><a:tbl><a:tblPr firstRow="1" bandRow="0"/><a:tblGrid>|}
    id id (e bx.x) (e bx.y) (e bx.w) (e bx.h);
  List.iter (fun s -> Printf.bprintf b {|<a:gridCol w="%d"/>|} (e (s *. bx.w))) ws;
  Buffer.add_string b "</a:tblGrid>";
  let rows = t.head :: t.rows in
  let count = List.length rows in
  let ncols = List.length ws in
  let nal = List.length al in
  List.iteri
    (fun ri (row : M.inline list list) ->
      let head = ri = 0 and last = ri = count - 1 in
      (* A total row: its first cell opens in bold. *)
      let total =
        (not head) && match row with ((r : M.inline) :: _) :: _ -> r.bold | _ -> false
      in
      Printf.bprintf b {|<a:tr h="%d">|} (e (row_h ri));
      for i = 0 to ncols - 1 do
        let cell = Option.value (List.nth_opt row i) ~default:[] in
        let algn =
          if nal = 0 then ""
          else
            match List.nth al (min i (nal - 1)) with
            | M.Right -> {| algn="r"|}
            | M.Center -> {| algn="ctr"|}
            | M.Left -> ""
        in
        let top, bottom, top_c, bottom_c, side, fill =
          match th.table with
          | "hairline" ->
              if head then (0., 0.75, th.ink, th.ink, 0., "<a:noFill/>")
              else (0., 0.5, th.ink, th.stroke, 0., "<a:noFill/>")
          | "grid" ->
              ( 0.5,
                0.5,
                th.stroke,
                th.stroke,
                0.5,
                if head then {|<a:solidFill><a:schemeClr val="bg2"/></a:solidFill>|}
                else "<a:noFill/>" )
          | _ ->
              (* booktabs *)
              let top, bottom = if head then (1., 0.75) else (0., 0.) in
              let bottom = if last then 1. else bottom in
              (top, bottom, th.ink, th.ink, 0., "<a:noFill/>")
        in
        let top, top_c = if total then (0.75, th.ink) else (top, top_c) in
        Printf.bprintf b
          {|<a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:pPr marL="0" indent="0"%s><a:buNone/></a:pPr>|}
          algn;
        cell_runs w b cell size ~head rels;
        Printf.bprintf b
          {|</a:p></a:txBody><a:tcPr marL="%d" marR="%d" marT="%d" marB="%d">%s%s%s%s%s</a:tcPr></a:tc>|}
          (e d.pad) (e d.pad)
          (e (d.pad *. 0.6))
          (e (d.pad *. 0.6))
          (ln "lnL" side th.stroke) (ln "lnR" side th.stroke) (ln "lnT" top top_c)
          (ln "lnB" bottom bottom_c) fill
      done;
      Buffer.add_string b "</a:tr>")
    rows;
  Buffer.add_string b "</a:tbl></a:graphicData></a:graphic></p:graphicFrame>"

(* ── Shapes ── *)

let text_box_pr =
  {|<a:bodyPr wrap="square" lIns="91440" tIns="91440" rIns="91440" bIns="91440"><a:noAutofit/></a:bodyPr>|}

(* A picture at [bx]: the picture layout's placeholder, or one placed among a content slide's
   pieces. *)
let picture w b id (f : M.figure) ?(ph = true) bx rels =
  match Hashtbl.find_opt w.pictures f.src with
  | Some (p : Lfm_office.Images.picture) when p.px > 0 && p.py > 0 ->
      let part =
        match Hashtbl.find_opt w.media f.src with
        | Some part -> part
        | None ->
            let ext = if p.ext = "png" then "png" else "jpg" in
            let part = Printf.sprintf "media/image%d.%s" (Hashtbl.length w.media + 1) ext in
            Hashtbl.replace w.media f.src part;
            w.media_parts <- ("ppt/" ^ part, p.bytes) :: w.media_parts;
            part
      in
      let rid = rel rels "image" ("../" ^ part) in
      Printf.bprintf b
        {|<p:pic><p:nvPicPr><p:cNvPr id="%d" name="Picture %d" descr="%s"/><p:cNvPicPr><a:picLocks noGrp="1" noChangeAspect="1"/></p:cNvPicPr><p:nvPr>%s</p:nvPr></p:nvPicPr><p:blipFill><a:blip r:embed="%s"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr>%s<a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:pic>|}
        id id (esc f.alt)
        (if ph then {|<p:ph type="pic" idx="1"/>|} else "")
        rid
        (xfrm (bx p))
  | _ -> ()

(* A content slide: its text in the body placeholder when it is all text, else text boxes, tables,
   boxes and pictures stacked where the slides print set them ({!Fit.layout}): a text box around
   its blocks by the inset, a table, box or picture at its own box. A block the print set nothing
   for is placed at the foot of the one before, without height. *)
let stack w b id (s : Slide.t) rels =
  let d = w.d in
  let all_text =
    List.for_all
      (fun (blk : M.block) ->
        match blk.kind with Para _ | List _ | Heading _ -> true | _ -> false)
      s.body
  in
  if all_text then begin
    placeholder b id "Content 2" {|<p:ph idx="1"/>|}
      (text w s.body d.body ~quiz:s.quiz ~explicit:false rels);
    id + 1
  end
  else begin
    let pieces = Fit.pieces w.geometry s.n in
    let bb = d.body_box in
    let foot = ref { bb with y = bb.y +. d.pad; h = 0. } in
    let place i =
      match List.find_opt (fun (p : Fit.piece) -> p.block = i) pieces with
      | Some p ->
          foot := { p.box with y = p.box.y +. p.box.h; h = 0. };
          (p.box, p.rows)
      | None -> (!foot, [])
    in
    let id = ref id and group = ref [] in
    let flush () =
      if !group <> [] then begin
        let g = List.rev !group in
        group := [];
        let boxes = List.map snd g in
        let top = List.fold_left (fun a (x : D.box) -> Float.min a x.y) infinity boxes in
        let bottom =
          List.fold_left (fun a (x : D.box) -> Float.max a (x.y +. x.h)) neg_infinity boxes
        in
        let first = List.hd boxes in
        let bx =
          {
            D.x = first.x -. d.pad;
            y = top -. d.pad;
            w = first.w +. (2. *. d.pad);
            h = bottom -. top +. (2. *. d.pad);
          }
        in
        Printf.bprintf b
          {|<p:sp><p:nvSpPr><p:cNvPr id="%d" name="Text %d"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr><p:spPr>%s<a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/></p:spPr>|}
          !id !id (xfrm bx);
        tx_body b text_box_pr (text w (List.map fst g) d.body ~quiz:s.quiz ~explicit:true rels);
        Buffer.add_string b "</p:sp>";
        incr id
      end
    in
    List.iteri
      (fun i (blk : M.block) ->
        match blk.kind with
        | Table t ->
            flush ();
            let bx, rows = place i in
            table w b !id t bx ~rows rels;
            incr id
        | Box children ->
            flush ();
            let bx, _ = place i in
            Printf.bprintf b
              {|<p:sp><p:nvSpPr><p:cNvPr id="%d" name="Note %d"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr><p:spPr>%s<a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:solidFill><a:schemeClr val="bg2"/></a:solidFill></p:spPr>|}
              !id !id (xfrm bx);
            tx_body b
              {|<a:bodyPr wrap="square" lIns="129540" tIns="91440" rIns="91440" bIns="91440"><a:noAutofit/></a:bodyPr>|}
              (text w children d.body ~quiz:None ~explicit:true rels);
            Buffer.add_string b "</p:sp>";
            Printf.bprintf b
              {|<p:sp><p:nvSpPr><p:cNvPr id="%d" name="Note bar %d">%s</p:cNvPr><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr>%s<a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:solidFill><a:schemeClr val="accent1"/></a:solidFill><a:ln><a:noFill/></a:ln></p:spPr></p:sp>|}
              (!id + 1) (!id + 1) decorative
              (xfrm { bx with w = 4.5 });
            id := !id + 2
        | Image f when Slide_html.pieces w.ctx blk > 0 ->
            flush ();
            let bx, _ = place i in
            picture w b !id f ~ph:false (fun _ -> bx) rels;
            incr id
        | Para _ | Heading _ | List _ -> group := (blk, fst (place i)) :: !group
        | _ -> ())
      s.body;
    flush ();
    !id
  end

let slide w (s : Slide.t) =
  let d = w.d in
  let rels = { rev = []; n = 0 } in
  ignore
    (rel rels "slideLayout"
       (Printf.sprintf "../slideLayouts/slideLayout%d.xml" (layout_index s.layout)));
  ignore (rel rels "notesSlide" (Printf.sprintf "../notesSlides/notesSlide%d.xml" s.n));
  let b = Buffer.create 8192 in
  Printf.bprintf b "%s<p:sld %s><p:cSld><p:spTree>%s" decl ns_p sp_tree_head;
  (match s.layout with
  | Cover ->
      placeholder b 2 "Title 1" {|<p:ph type="ctrTitle"/>|}
        (one w s.title rels { plain with dark = true });
      if s.sub <> [] then
        placeholder b 3 "Subtitle 2" {|<p:ph type="subTitle" idx="1"/>|}
          (one w s.sub rels { plain with dark = true })
  | Section ->
      placeholder b 2 "Title 1" {|<p:ph type="title"/>|} (one w s.title rels plain);
      if s.sub <> [] then
        placeholder b 3 "Text 2" {|<p:ph type="body" idx="1"/>|} (one w s.sub rels plain)
  | Two | Picture | Statement | Content ->
      placeholder b 2 "Title 1" {|<p:ph type="title"/>|} (one w s.title rels plain);
      let id =
        match (s.layout, s.body) with
        | Two, { kind = Columns { cols; _ }; _ } :: _ ->
            List.fold_left
              (fun (id, i) col ->
                placeholder b id (Printf.sprintf "Content %d" id)
                  (Printf.sprintf {|<p:ph sz="half" idx="%d"/>|} (i + 1))
                  (text w col d.body ~quiz:None ~explicit:false rels);
                (id + 1, i + 1))
              (3, 0) cols
            |> fst
        | Picture, { kind = Image f; _ } :: _ ->
            picture w b 3 f (fun p -> D.picture w.d ~px:p.px ~py:p.py) rels;
            4
        | Statement, { kind = Box children; _ } :: _ ->
            placeholder b 3 "Statement 2" {|<p:ph idx="1"/>|}
              (text w children d.quote ~quiz:None ~explicit:false rels);
            4
        | _ -> stack w b 3 s rels
      in
      Printf.bprintf b
        {|<p:sp><p:nvSpPr><p:cNvPr id="%d" name="Slide Number"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="sldNum" sz="quarter" idx="12"/></p:nvPr></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/><a:p>%s</a:p></p:txBody></p:sp>|}
        id (slide_num_field w.lang));
  Buffer.add_string b "</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>";
  (Buffer.contents b, relationships (List.rev rels.rev))

(* A slide's notes page: the slide above, its notes below, a quiz's answer as their last line. *)
let notes w (s : Slide.t) =
  let rels = { rev = []; n = 0 } in
  ignore (rel rels "notesMaster" "../notesMasters/notesMaster1.xml");
  ignore (rel rels "slide" (Printf.sprintf "../slides/slide%d.xml" s.n));
  let ps = text w s.notes w.d.notes ~quiz:None ~explicit:false rels in
  let ps =
    match s.quiz with
    | Some q ->
        ps
        @ [
            {
              ppr =
                {|<a:pPr marL="0" indent="0"><a:spcBef><a:spcPts val="600"/></a:spcBef><a:buNone/></a:pPr>|};
              body =
                (one w
                   [ { (M.run (answer_label w.lang ^ ": " ^ Slide.answer q)) with bold = true } ]
                   rels plain
                |> List.hd)
                  .body;
            };
          ]
    | None -> ps
  in
  let b = Buffer.create 2048 in
  Printf.bprintf b
    {|%s<p:notes %s><p:cSld><p:spTree>%s<p:sp><p:nvSpPr><p:cNvPr id="2" name="Slide Image 1"/><p:cNvSpPr><a:spLocks noGrp="1" noRot="1" noChangeAspect="1"/></p:cNvSpPr><p:nvPr><p:ph type="sldImg"/></p:nvPr></p:nvSpPr><p:spPr/></p:sp>|}
    decl ns_p sp_tree_head;
  placeholder b 3 "Notes 2" {|<p:ph type="body" idx="1"/>|} ps;
  Buffer.add_string b
    "</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:notes>";
  (Buffer.contents b, relationships (List.rev rels.rev))

(* ── Master, layouts, notes master ── *)

let master w =
  let d = w.d in
  let th = d.theme in
  let bold = if th.heading_bold then {| b="1"|} else "" in
  let b = Buffer.create 8192 in
  Printf.bprintf b
    {|%s<p:sldMaster %s><p:cSld><p:bg><p:bgPr><a:solidFill><a:schemeClr val="bg1"/></a:solidFill><a:effectLst/></p:bgPr></p:bg><p:spTree>%s|}
    decl ns_p sp_tree_head;
  Printf.bprintf b
    {|<p:sp><p:nvSpPr><p:cNvPr id="2" name="Title Placeholder 1"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr><p:spPr>%s</p:spPr><p:txBody><a:bodyPr vert="horz" lIns="91440" tIns="91440" rIns="91440" bIns="91440" rtlCol="0" anchor="b"><a:noAutofit/></a:bodyPr><a:lstStyle/><a:p><a:r><a:rPr lang="en"/><a:t>Title</a:t></a:r></a:p></p:txBody></p:sp>|}
    (xfrm d.title_box);
  Printf.bprintf b
    {|<p:sp><p:nvSpPr><p:cNvPr id="3" name="Text Placeholder 2"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr><p:spPr>%s</p:spPr><p:txBody><a:bodyPr vert="horz" lIns="91440" tIns="91440" rIns="91440" bIns="91440" rtlCol="0"><a:noAutofit/></a:bodyPr><a:lstStyle/><a:p><a:pPr lvl="0"/><a:r><a:rPr lang="en"/><a:t>Text</a:t></a:r></a:p></p:txBody></p:sp>|}
    (xfrm d.body_box);
  Printf.bprintf b
    {|<p:sp><p:nvSpPr><p:cNvPr id="4" name="Slide Number Placeholder 3"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="sldNum" sz="quarter" idx="12"/></p:nvPr></p:nvSpPr><p:spPr>%s</p:spPr><p:txBody><a:bodyPr vert="horz" lIns="0" tIns="0" rIns="0" bIns="0" rtlCol="0" anchor="ctr"/><a:lstStyle><a:lvl1pPr algn="r"><a:defRPr sz="%d"><a:solidFill><a:schemeClr val="tx2"/></a:solidFill><a:latin typeface="+mn-lt"/></a:defRPr></a:lvl1pPr></a:lstStyle><a:p>%s</a:p></p:txBody></p:sp>|}
    (xfrm d.number_box) (pts d.number) (slide_num_field "en");
  Printf.bprintf b "</p:spTree></p:cSld>%s<p:sldLayoutIdLst>" clr_map;
  List.iteri
    (fun i _ -> Printf.bprintf b {|<p:sldLayoutId id="%d" r:id="rId%d"/>|} (2147483649 + i) (i + 1))
    Slide.layouts;
  Printf.bprintf b
    {|</p:sldLayoutIdLst><p:txStyles><p:titleStyle><a:lvl1pPr algn="l" defTabSz="914400" rtl="0" eaLnBrk="1" latinLnBrk="0" hangingPunct="1"><a:lnSpc><a:spcPct val="90000"/></a:lnSpc><a:spcBef><a:spcPct val="0"/></a:spcBef><a:buNone/><a:defRPr sz="%d"%s kern="1200"><a:solidFill><a:schemeClr val="%s"/></a:solidFill><a:latin typeface="+mj-lt"/><a:ea typeface="+mj-ea"/><a:cs typeface="+mj-cs"/></a:defRPr></a:lvl1pPr></p:titleStyle><p:bodyStyle>|}
    (pts d.head) bold
    (if th.heading_accent then "accent1" else "tx1");
  let ind = D.indent d.body in
  Array.iteri
    (fun i mark ->
      Printf.bprintf b
        {|<a:lvl%dpPr marL="%d" indent="%d" algn="l" defTabSz="914400" rtl="0" eaLnBrk="1" latinLnBrk="0" hangingPunct="1"><a:lnSpc><a:spcPct val="100000"/></a:lnSpc><a:spcBef><a:spcPts val="%d"/></a:spcBef><a:buClr><a:schemeClr val="accent1"/></a:buClr><a:buFont typeface="+mn-lt"/><a:buChar char="%s"/><a:defRPr sz="%d" kern="1200"><a:solidFill><a:schemeClr val="tx1"/></a:solidFill><a:latin typeface="+mn-lt"/><a:ea typeface="+mn-ea"/><a:cs typeface="+mn-cs"/></a:defRPr></a:lvl%dpPr>|}
        (i + 1)
        (e (ind *. float_of_int (i + 1)))
        (-e ind)
        (pts (d.body *. 0.5))
        (esc mark) (pts d.body) (i + 1))
    w.bullets;
  Printf.bprintf b
    {|</p:bodyStyle><p:otherStyle><a:defPPr><a:defRPr lang="en"/></a:defPPr><a:lvl1pPr marL="0" algn="l" defTabSz="914400" rtl="0" eaLnBrk="1" latinLnBrk="0" hangingPunct="1"><a:defRPr sz="%d" kern="1200"><a:solidFill><a:schemeClr val="tx1"/></a:solidFill><a:latin typeface="+mn-lt"/><a:ea typeface="+mn-ea"/><a:cs typeface="+mn-cs"/></a:defRPr></a:lvl1pPr></p:otherStyle></p:txStyles></p:sldMaster>|}
    (pts d.small);
  Buffer.contents b

let layout w (l : Slide.layout) =
  let d = w.d in
  let b = Buffer.create 4096 in
  let ph id name typ bx body lst =
    Printf.bprintf b
      {|<p:sp><p:nvSpPr><p:cNvPr id="%d" name="%s"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr>%s</p:nvPr></p:nvSpPr><p:spPr>%s</p:spPr><p:txBody>%s<a:lstStyle>%s</a:lstStyle><a:p><a:r><a:rPr lang="en"/><a:t>%s</a:t></a:r></a:p></p:txBody></p:sp>|}
      id name typ (xfrm bx) body lst name
  in
  let body_pr anchor =
    Printf.sprintf
      {|<a:bodyPr lIns="91440" tIns="91440" rIns="91440" bIns="91440" anchor="%s"><a:noAutofit/></a:bodyPr>|}
      anchor
  in
  let accent ?(fill = "accent1") id bx =
    Printf.bprintf b
      {|<p:sp><p:nvSpPr><p:cNvPr id="%d" name="Accent">%s</p:cNvPr><p:cNvSpPr/><p:nvPr userDrawn="1"/></p:nvSpPr><p:spPr>%s<a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:solidFill><a:schemeClr val="%s"/></a:solidFill><a:ln><a:noFill/></a:ln></p:spPr></p:sp>|}
      id decorative (xfrm bx) fill
  in
  let number () =
    Printf.bprintf b
      {|<p:sp><p:nvSpPr><p:cNvPr id="9" name="Slide Number Placeholder 8"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="sldNum" sz="quarter" idx="12"/></p:nvPr></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/><a:p>%s</a:p></p:txBody></p:sp>|}
      (slide_num_field "en")
  in
  let bold = if d.theme.heading_bold then {| b="1"|} else "" in
  let title () = ph 2 "Title 1" {|<p:ph type="title"/>|} d.title_box (body_pr "b") "" in
  let bg =
    match l with
    | Cover ->
        {|<p:bg><p:bgPr><a:solidFill><a:schemeClr val="accent1"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>|}
    | Section ->
        {|<p:bg><p:bgPr><a:solidFill><a:schemeClr val="bg2"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>|}
    | _ -> ""
  in
  Printf.bprintf b {|%s<p:sldLayout %s type="%s" preserve="1"><p:cSld name="%s">%s<p:spTree>%s|}
    decl ns_p (Slide.layout_type l) (Slide.layout_name l) bg sp_tree_head;
  (match l with
  | Cover ->
      ph 2 "Title 1" {|<p:ph type="ctrTitle"/>|} d.cover_title (body_pr "b")
        (Printf.sprintf
           {|<a:lvl1pPr algn="l"><a:defRPr sz="%d"%s><a:solidFill><a:schemeClr val="bg1"/></a:solidFill></a:defRPr></a:lvl1pPr>|}
           (pts d.cover) bold);
      ph 3 "Subtitle 2" {|<p:ph type="subTitle" idx="1"/>|} d.cover_sub (body_pr "t")
        (Printf.sprintf
           {|<a:lvl1pPr marL="0" indent="0" algn="l"><a:buNone/><a:defRPr sz="%d"><a:solidFill><a:schemeClr val="bg1"><a:alpha val="85000"/></a:schemeClr></a:solidFill></a:defRPr></a:lvl1pPr>|}
           (pts d.sub));
      accent ~fill:"bg1" 4 d.cover_bar
  | Section ->
      ph 2 "Title 1" {|<p:ph type="title"/>|} d.section_title (body_pr "b")
        (Printf.sprintf {|<a:lvl1pPr><a:defRPr sz="%d"/></a:lvl1pPr>|} (pts d.section));
      ph 3 "Text 2" {|<p:ph type="body" idx="1"/>|} d.section_sub (body_pr "t")
        (Printf.sprintf
           {|<a:lvl1pPr marL="0" indent="0"><a:buNone/><a:defRPr sz="%d"><a:solidFill><a:schemeClr val="tx2"/></a:solidFill></a:defRPr></a:lvl1pPr>|}
           (pts d.sub));
      accent 4 d.section_bar;
      number ()
  | Content ->
      title ();
      ph 3 "Content 2" {|<p:ph idx="1"/>|} d.body_box (body_pr "t") "";
      accent 4 d.bar;
      number ()
  | Two ->
      title ();
      ph 3 "Content 2" {|<p:ph sz="half" idx="1"/>|} d.left (body_pr "t") "";
      ph 4 "Content 3" {|<p:ph sz="half" idx="2"/>|} d.right (body_pr "t") "";
      accent 5 d.bar;
      number ()
  | Picture ->
      title ();
      Printf.bprintf b
        {|<p:sp><p:nvSpPr><p:cNvPr id="3" name="Picture 2"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="pic" idx="1"/></p:nvPr></p:nvSpPr><p:spPr>%s</p:spPr><p:txBody><a:bodyPr/><a:lstStyle><a:lvl1pPr marL="0" indent="0"><a:buNone/></a:lvl1pPr></a:lstStyle><a:p><a:endParaRPr lang="en"/></a:p></p:txBody></p:sp>|}
        (xfrm d.body_box);
      accent 4 d.bar;
      number ()
  | Statement ->
      title ();
      ph 3 "Statement 2" {|<p:ph idx="1"/>|} d.statement (body_pr "ctr")
        (Printf.sprintf
           {|<a:lvl1pPr marL="0" indent="0"><a:spcBef><a:spcPts val="0"/></a:spcBef><a:buNone/><a:defRPr sz="%d" i="1"><a:solidFill><a:schemeClr val="accent1"/></a:solidFill></a:defRPr></a:lvl1pPr>|}
           (pts d.quote));
      accent 4 d.bar;
      number ());
  Buffer.add_string b
    "</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>";
  Buffer.contents b

let notes_master paper =
  let np = D.notes_page paper in
  Printf.sprintf
    {|%s<p:notesMaster %s><p:cSld><p:bg><p:bgRef idx="1001"><a:schemeClr val="bg1"/></p:bgRef></p:bg><p:spTree>%s<p:sp><p:nvSpPr><p:cNvPr id="2" name="Slide Image Placeholder 1"/><p:cNvSpPr><a:spLocks noGrp="1" noRot="1" noChangeAspect="1"/></p:cNvSpPr><p:nvPr><p:ph type="sldImg" idx="2"/></p:nvPr></p:nvSpPr><p:spPr>%s<a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/><a:ln w="6350"><a:solidFill><a:schemeClr val="tx2"/></a:solidFill></a:ln></p:spPr></p:sp><p:sp><p:nvSpPr><p:cNvPr id="3" name="Notes Placeholder 2"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="body" sz="quarter" idx="3"/></p:nvPr></p:nvSpPr><p:spPr>%s</p:spPr><p:txBody><a:bodyPr vert="horz" lIns="0" tIns="0" rIns="0" bIns="0" rtlCol="0"/><a:lstStyle/><a:p><a:pPr lvl="0"/><a:r><a:rPr lang="en"/><a:t>Notes</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld>%s<p:notesStyle><a:lvl1pPr marL="0" algn="l" defTabSz="914400" rtl="0" eaLnBrk="1" latinLnBrk="0" hangingPunct="1"><a:spcBef><a:spcPts val="400"/></a:spcBef><a:defRPr sz="1200" kern="1200"><a:solidFill><a:schemeClr val="tx1"/></a:solidFill><a:latin typeface="+mn-lt"/><a:ea typeface="+mn-ea"/><a:cs typeface="+mn-cs"/></a:defRPr></a:lvl1pPr></p:notesStyle></p:notesMaster>|}
    decl ns_p sp_tree_head (xfrm np.image) (xfrm np.text) clr_map

(* ── The package ── *)

let created = "2026-01-01T00:00:00Z"

let write ~(ctx : Slide_html.ctx) ~(embedded : embedded) ~geometry ~(paper : Lfm_office.Paper.t)
    ~lang ~title ~product ~seller (slides : Slide.t list) =
  let design = ctx.design and pictures = ctx.pictures in
  let th = design.theme in
  let regular = regular_of embedded th.text in
  let w =
    {
      d = design;
      lang = esc lang;
      pictures;
      media = Hashtbl.create 4;
      media_parts = [];
      bullets =
        [|
          glyph regular [ 0x2022; 0x2D ];
          glyph regular [ 0x2013; 0x2D ];
          glyph regular [ 0x25E6; 0xB7; 0x2D ];
        |];
      boxes = checkboxes regular th.text;
      geometry;
      ctx;
    }
  in
  let slide_parts =
    List.concat_map
      (fun (s : Slide.t) ->
        let x, xr = slide w s and nx, nr = notes w s in
        [
          (Printf.sprintf "ppt/slides/slide%d.xml" s.n, x);
          (Printf.sprintf "ppt/slides/_rels/slide%d.xml.rels" s.n, xr);
          (Printf.sprintf "ppt/notesSlides/notesSlide%d.xml" s.n, nx);
          (Printf.sprintf "ppt/notesSlides/_rels/notesSlide%d.xml.rels" s.n, nr);
        ])
      slides
  in
  let count = List.length slides in
  (* Content types. *)
  let types = Buffer.create 4096 in
  Buffer.add_string types
    (decl
   ^ {|<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/><Default Extension="jpg" ContentType="image/jpeg"/><Default Extension="fntdata" ContentType="application/x-fontdata"/>|}
    );
  let override part ct =
    Printf.bprintf types {|<Override PartName="/%s" ContentType="%s"/>|} part ct
  in
  override "ppt/presentation.xml" (ct_p ^ "presentation.main+xml");
  override "ppt/slideMasters/slideMaster1.xml" (ct_p ^ "slideMaster+xml");
  override "ppt/notesMasters/notesMaster1.xml" (ct_p ^ "notesMaster+xml");
  override "ppt/theme/theme1.xml" "application/vnd.openxmlformats-officedocument.theme+xml";
  override "ppt/theme/theme2.xml" "application/vnd.openxmlformats-officedocument.theme+xml";
  override "ppt/presProps.xml" (ct_p ^ "presProps+xml");
  override "ppt/viewProps.xml" (ct_p ^ "viewProps+xml");
  override "ppt/tableStyles.xml" (ct_p ^ "tableStyles+xml");
  override "docProps/core.xml" "application/vnd.openxmlformats-package.core-properties+xml";
  override "docProps/app.xml"
    "application/vnd.openxmlformats-officedocument.extended-properties+xml";
  List.iter
    (fun (s : Slide.t) ->
      override (Printf.sprintf "ppt/slides/slide%d.xml" s.n) (ct_p ^ "slide+xml");
      override (Printf.sprintf "ppt/notesSlides/notesSlide%d.xml" s.n) (ct_p ^ "notesSlide+xml"))
    slides;
  List.iteri
    (fun i _ ->
      override
        (Printf.sprintf "ppt/slideLayouts/slideLayout%d.xml" (i + 1))
        (ct_p ^ "slideLayout+xml"))
    Slide.layouts;
  Buffer.add_string types "</Types>";
  (* The presentation and its relationships. *)
  let pr = { rev = []; n = 0 } in
  let master_rel = rel pr "slideMaster" "slideMasters/slideMaster1.xml" in
  let notes_rel = rel pr "notesMaster" "notesMasters/notesMaster1.xml" in
  let sld_ids = Buffer.create 512 in
  List.iteri
    (fun i (s : Slide.t) ->
      let id = rel pr "slide" (Printf.sprintf "slides/slide%d.xml" s.n) in
      Printf.bprintf sld_ids {|<p:sldId id="%d" r:id="%s"/>|} (256 + i) id)
    slides;
  ignore (rel pr "presProps" "presProps.xml");
  ignore (rel pr "viewProps" "viewProps.xml");
  ignore (rel pr "theme" "theme/theme1.xml");
  ignore (rel pr "tableStyles" "tableStyles.xml");
  let font_list = Buffer.create 512 in
  let font_parts =
    List.mapi
      (fun i (p : font_part) -> (Printf.sprintf "fonts/font%d.fntdata" (i + 1), p))
      embedded.parts
  in
  if font_parts <> [] then begin
    Buffer.add_string font_list "<p:embeddedFontLst>";
    let rec group = function
      | [] -> ()
      | (_, (p : font_part)) :: _ as all ->
          let mine, rest = List.partition (fun (_, (q : font_part)) -> q.family = p.family) all in
          Printf.bprintf font_list {|<p:embeddedFont><p:font typeface="%s"/>|} (esc p.family);
          (* Slots in schema order: regular, bold, italic, boldItalic. *)
          List.iter
            (fun slot ->
              List.iter
                (fun (part, (q : font_part)) ->
                  if q.slot = slot then
                    Printf.bprintf font_list {|<p:%s r:id="%s"/>|}
                      (match slot with
                      | S.Regular -> "regular"
                      | S.Bold -> "bold"
                      | S.Italic -> "italic"
                      | S.Bold_italic -> "boldItalic")
                      (rel pr "font" part))
                mine)
            slots;
          Buffer.add_string font_list "</p:embeddedFont>";
          group rest
    in
    group font_parts;
    Buffer.add_string font_list "</p:embeddedFontLst>"
  end;
  let presentation =
    Printf.sprintf
      {|%s<p:presentation %s saveSubsetFonts="0"%s><p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="%s"/></p:sldMasterIdLst><p:notesMasterIdLst><p:notesMasterId r:id="%s"/></p:notesMasterIdLst>%s<p:sldSz cx="%d" cy="%d"/><p:notesSz cx="%d" cy="%d"/>%s<p:defaultTextStyle><a:defPPr><a:defRPr lang="%s"/></a:defPPr><a:lvl1pPr marL="0" algn="l" defTabSz="914400" rtl="0" eaLnBrk="1" latinLnBrk="0" hangingPunct="1"><a:defRPr sz="%d" kern="1200"><a:solidFill><a:schemeClr val="tx1"/></a:solidFill><a:latin typeface="+mn-lt"/><a:ea typeface="+mn-ea"/><a:cs typeface="+mn-cs"/></a:defRPr></a:lvl1pPr></p:defaultTextStyle></p:presentation>|}
      decl ns_p
      (if font_parts <> [] then {| embedTrueTypeFonts="1"|} else "")
      master_rel notes_rel
      (if slides = [] then "" else "<p:sldIdLst>" ^ Buffer.contents sld_ids ^ "</p:sldIdLst>")
      (e D.width) (e D.height) (mm_emu paper.width_mm) (mm_emu paper.height_mm)
      (Buffer.contents font_list) w.lang (pts design.body)
  in
  let drawing = decl ^ T.drawingml th in
  let layouts = Slide.layouts in
  let master_rels =
    List.mapi
      (fun i _ ->
        Printf.sprintf
          {|<Relationship Id="rId%d" Type="%sslideLayout" Target="../slideLayouts/slideLayout%d.xml"/>|}
          (i + 1) rel_t (i + 1))
      layouts
    @ [
        Printf.sprintf {|<Relationship Id="rId%d" Type="%stheme" Target="../theme/theme1.xml"/>|}
          (List.length layouts + 1)
          rel_t;
      ]
  in
  let parts =
    [
      ( "_rels/.rels",
        relationships
          [
            {|<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/>|};
            {|<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>|};
            {|<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>|};
          ] );
      ( "docProps/core.xml",
        Printf.sprintf
          {|%s<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><dc:title>%s</dc:title><dc:subject>%s</dc:subject><dc:creator>%s</dc:creator><cp:lastModifiedBy>%s</cp:lastModifiedBy><dc:language>%s</dc:language><dcterms:created xsi:type="dcterms:W3CDTF">%s</dcterms:created><dcterms:modified xsi:type="dcterms:W3CDTF">%s</dcterms:modified></cp:coreProperties>|}
          decl (esc title) (esc product) (esc seller) (esc seller) w.lang created created );
      ( "docProps/app.xml",
        Printf.sprintf
          {|%s<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties"><Application>lfm</Application><PresentationFormat>Widescreen</PresentationFormat><Slides>%d</Slides><Notes>%d</Notes><Company>%s</Company></Properties>|}
          decl count count (esc seller) );
      ("ppt/presentation.xml", presentation);
      ("ppt/_rels/presentation.xml.rels", relationships (List.rev pr.rev));
      ("ppt/presProps.xml", decl ^ "<p:presentationPr " ^ ns_p ^ "/>");
      ( "ppt/viewProps.xml",
        decl ^ "<p:viewPr " ^ ns_p
        ^ {|><p:normalViewPr><p:restoredLeft sz="15620"/><p:restoredTop sz="94660"/></p:normalViewPr><p:gridSpacing cx="76200" cy="76200"/></p:viewPr>|}
      );
      ( "ppt/tableStyles.xml",
        decl
        ^ {|<a:tblStyleLst xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" def="{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}"/>|}
      );
      ("ppt/theme/theme1.xml", drawing);
      ("ppt/theme/theme2.xml", drawing);
      ("ppt/slideMasters/slideMaster1.xml", master w);
      ("ppt/slideMasters/_rels/slideMaster1.xml.rels", relationships master_rels);
      ("ppt/notesMasters/notesMaster1.xml", notes_master paper);
      ( "ppt/notesMasters/_rels/notesMaster1.xml.rels",
        relationships
          [
            Printf.sprintf {|<Relationship Id="rId1" Type="%stheme" Target="../theme/theme2.xml"/>|}
              rel_t;
          ] );
    ]
    @ List.concat
        (List.mapi
           (fun i l ->
             [
               (Printf.sprintf "ppt/slideLayouts/slideLayout%d.xml" (i + 1), layout w l);
               ( Printf.sprintf "ppt/slideLayouts/_rels/slideLayout%d.xml.rels" (i + 1),
                 relationships
                   [
                     Printf.sprintf
                       {|<Relationship Id="rId1" Type="%sslideMaster" Target="../slideMasters/slideMaster1.xml"/>|}
                       rel_t;
                   ] );
             ])
           layouts)
    @ slide_parts
  in
  (* [Content_Types].xml first, as Office writes it; then the parts by name; media; faces. *)
  let entries =
    Zip.File ("[Content_Types].xml", Buffer.contents types)
    :: List.map (fun (n, d) -> Zip.File (n, d)) (List.sort compare parts)
    @ List.map (fun (n, d) -> Zip.File (n, d)) (List.sort compare w.media_parts)
    @ List.map
        (fun (name, (p : font_part)) ->
          Zip.Deflated { name = "ppt/" ^ name; data = p.data; crc = p.crc; size = p.size })
        font_parts
  in
  Zip.pack ~deflate:Lfm_native.Deflate.compressor ~date:(2026, 1, 1) entries

(* ── The package check ── *)

module P = Lfm_office.Package_check

let fault = "This is lfm's fault: report it with the deck."

(* Relationships of a part by type suffix, as (id, resolved target). *)
let rels_of (p : P.package) source kind =
  let rels_name =
    let dir = Filename.dirname source and base = Filename.basename source in
    (if dir = "." then "" else dir ^ "/") ^ "_rels/" ^ base ^ ".rels"
  in
  match P.part p rels_name with
  | None -> []
  | Some d ->
      List.filter_map
        (fun (n, a) ->
          if P.local n <> "Relationship" then None
          else
            let ty = Option.value (List.assoc_opt "Type" a) ~default:"" in
            let id = Option.value (List.assoc_opt "Id" a) ~default:"" in
            if String.ends_with ~suffix:("/" ^ kind) ty then
              Option.map (fun (t, _) -> (id, t)) (P.relationship p ~source id)
            else None)
        (P.tags d)

let deck_refs (p : P.package) add =
  match P.part p "ppt/presentation.xml" with
  | None -> add "The package has no ppt/presentation.xml."
  | Some pres ->
      let t = P.tags pres in
      let target id = Option.map fst (P.relationship p ~source:"ppt/presentation.xml" id) in
      let rid a =
        List.find_map (fun (k, v) -> if P.local k = "id" && k <> "id" then Some v else None) a
      in
      let kind_of path =
        if String.starts_with ~prefix:"ppt/slides/" path then "slide"
        else if String.starts_with ~prefix:"ppt/slideMasters/" path then "slideMaster"
        else if String.starts_with ~prefix:"ppt/notesMasters/" path then "notesMaster"
        else if String.starts_with ~prefix:"ppt/fonts/" path then "font"
        else "other"
      in
      let seen = Hashtbl.create 16 in
      let expect what a =
        match Option.bind (rid a) target with
        | Some path when kind_of path = what -> Some path
        | Some path ->
            add (Printf.sprintf "ppt/presentation.xml: a %s entry points at %s." what path);
            None
        | None -> None (* a dangling id is reported already *)
      in
      let masters = ref [] and slides = ref [] in
      List.iter
        (fun (n, a) ->
          match P.local n with
          | "sldMasterId" ->
              Option.iter (fun m -> masters := m :: !masters) (expect "slideMaster" a)
          | "notesMasterId" -> ignore (expect "notesMaster" a)
          | "sldId" ->
              let id = Option.bind (List.assoc_opt "id" a) int_of_string_opt in
              (match id with
              | Some i when i >= 256 && not (Hashtbl.mem seen i) -> Hashtbl.replace seen i ()
              | _ ->
                  add
                    (Printf.sprintf
                       "ppt/presentation.xml: the slide id %s is not unique or below 256."
                       (Option.value (List.assoc_opt "id" a) ~default:"")));
              Option.iter (fun s -> slides := s :: !slides) (expect "slide" a)
          | "regular" | "bold" | "italic" | "boldItalic" -> (
              match expect "font" a with
              | None -> ()
              | Some path -> (
                  match Hashtbl.find_opt p.names path with
                  | None -> ()
                  | Some h ->
                      let ok =
                        match P.head h 36 with
                        | Some d ->
                            String.length d = 36
                            && Int32.to_int (String.get_int32_le d 0) = h.size
                            && String.get_int32_le d 8 = 0x00020001l
                            && String.get_uint16_le d 34 = 0x504C
                        | None -> false
                      in
                      if not ok then
                        add
                          (Printf.sprintf "%s is no Embedded OpenType font PowerPoint reads." path))
              )
          | _ -> ())
        t;
      if !masters = [] then add "ppt/presentation.xml names no slide master.";
      (* Every slide on a layout of a master, with its notes. *)
      List.iter
        (fun s ->
          (match rels_of p s "slideLayout" with
          | [ (_, l) ] -> (
              match rels_of p l "slideMaster" with
              | [ (_, m) ] when List.mem m !masters -> ()
              | _ -> add (Printf.sprintf "%s is not on a slide master of the presentation." l))
          | _ -> add (Printf.sprintf "%s has no single slide layout." s));
          match rels_of p s "notesSlide" with
          | [ (_, n) ] -> (
              match rels_of p n "slide" with
              | [ (_, back) ] when back = s -> ()
              | _ -> add (Printf.sprintf "%s does not point back at %s." n s))
          | _ -> add (Printf.sprintf "%s has no notes page." s))
        (List.rev !slides);
      (* Every master's layouts listed and present. *)
      List.iter
        (fun m ->
          match P.part p m with
          | None -> ()
          | Some md ->
              let layouts = rels_of p m "slideLayout" in
              List.iter
                (fun (n, a) ->
                  if P.local n = "sldLayoutId" then
                    match rid a with
                    | Some id when List.mem_assoc id layouts -> ()
                    | _ -> add (Printf.sprintf "%s: a slide layout id names no layout." m))
                (P.tags md))
        !masters

let check ~rule ~file bytes =
  P.check ~format:Pptx ~app:"PowerPoint" ~rule ~fix:fault ~more:deck_refs ~file bytes

(* ── Tests ── *)

let%fixture lora () =
  let faces =
    List.map
      (fun n ->
        let bytes = Option.get (Fs.read ("../book/data/fonts/" ^ n ^ ".bin")) in
        { Lfm_office.Fonts.file = n ^ ".ttf"; bytes; face = Result.get_ok (S.read bytes) })
      [ "Lora-Regular"; "Lora-Bold"; "Lora-Italic"; "Lora-BoldItalic" ]
  in
  { Lfm_office.Fonts.faces; licences = [] }

let%fixture png =
  "\x89PNG\r\n\
   \x1a\n\
   \x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00\x1f\x15\xc4\x89\x00\x00\x00\x00IEND\xaeB`\x82"

let%fixture blk kind = { M.kind; line = 0; center = false }
let%fixture r = M.run
let%fixture para ins = blk (M.Para ins)

let%fixture items ?(ordered = false) l =
  blk
    (M.List
       {
         ordered;
         items =
           List.map
             (fun (level, inl) -> { M.level; check = false; checked = false; inlines = inl })
             l;
       })

(* Every layout, a quiz, a table with a link and a total row, a box, columns, a picture, notes. *)
let%fixture slides () =
  let s n layout ?(sub = []) ?(notes = []) ?quiz title body =
    { Slide.n; line = n; layout; title = [ r title ]; title_level = 1; sub; body; notes; quiz }
  in
  let quiz =
    {
      M.kind =
        List
          {
            ordered = false;
            items =
              List.map
                (fun (t, c) -> { M.level = 0; check = true; checked = c; inlines = [ r t ] })
                [ ("Water", false); ("CO₂", true); ("Sand", false) ];
          };
      line = 42;
      center = false;
    }
  in
  let link = { (r "the guide") with link = Some "https://example.org/a?b=1&c=2" } in
  [
    s 1 Cover "Fire Safety Briefing" []
      ~sub:[ r "For every team"; { (r "Riverside") with fill = true } ];
    s 2 Section "Part one: the basics" [] ~sub:[ r "What to do first" ];
    s 3 Content "Raise the alarm"
      [
        para [ r "Read "; link; r " before you start." ];
        blk (M.Heading (3, [ r "Then" ]));
        items [ (0, [ r "Shout" ]); (1, [ r "Loudly" ]); (2, [ r "Very" ]); (0, [ r "Call 112" ]) ];
        items ~ordered:true [ (0, [ r "First" ]); (1, [ r "Second" ]) ];
      ]
      ~notes:[ para [ r "See "; link ] ];
    s 4 Content "Which extinguisher for a server fire?"
      [ para [ r "Pick one." ]; quiz ]
      ~quiz
      ~notes:[ para [ r "CO₂ leaves no residue." ] ];
    s 5 Content "Where things are"
      [
        para [ { (r "Know") with bold = true }; r " the places." ];
        blk
          (M.Table
             {
               align = [ None; Some M.Right ];
               head = [ [ r "Item" ]; [ r "Floor" ] ];
               rows =
                 [
                   [
                     [ { (r "Extinguisher") with link = Some "https://example.org/x" } ]; [ r "2" ];
                   ];
                   [ [ { (r "Total") with bold = true } ]; [ r "3" ] ];
                 ];
             });
        blk (M.Box [ para [ r "A note." ]; items [ (0, [ r "inside" ]) ] ]);
        items [ (0, [ r "after the box" ]); (1, [ r "deeper" ]) ];
      ];
    s 6 Two "Do and don't"
      [
        blk
          (M.Columns
             {
               cols = [ [ items [ (0, [ r "Do" ]) ] ]; [ items [ (0, [ r "Don't" ]) ] ] ];
               widths = [ 1.; 1. ];
             });
      ];
    s 7 Picture "The exit plan"
      [ blk (M.Image { src = "images/plan.png"; alt = "Plan \"A\""; size = M.Fit }) ];
    s 8 Statement "Remember" [ blk (M.Box [ para [ r "Safety first." ] ]) ];
  ]

let%fixture ctx () =
  let fonts = lora () in
  let theme =
    T.resolve
      { T.empty_look with text_font = "Lora"; accent_color = "#9C4A2C"; heading_color = "accent" }
  in
  let regular = Lfm_office.Fonts.regular fonts "Lora" in
  let pictures = Hashtbl.create 1 in
  Hashtbl.replace pictures "images/plan.png"
    { Lfm_office.Images.src = "images/plan.png"; bytes = png; ext = "png"; px = 1800; py = 1000 };
  { Slide_html.design = D.make theme ~text:regular ~heading:regular; fonts; pictures }

let%fixture written () =
  let ctx = ctx () in
  let slides = slides () in
  let geometry = Result.get_ok (Fit.layout ctx ~papers:[ Lfm_office.Paper.a4 ] ~lang:"en" slides) in
  let embedded = embed ctx.fonts ~families:(T.families ctx.design.theme) in
  let write () =
    write ~ctx ~embedded ~geometry ~paper:Lfm_office.Paper.a4 ~lang:"en" ~title:"Fire Safety"
      ~product:"Briefing Kit" ~seller:"Riverside Press" slides
  in
  let a = write () in
  (a, write (), geometry)

let%fixture part pptx name =
  match Zip.read pptx with
  | Ok hs -> Result.get_ok (Zip.contents (List.find (fun (h : Zip.header) -> h.name = name) hs))
  | Error e -> failwith e

let%fixture count s sub =
  let rec go from n = match Text.find ~from s sub with Some i -> go (i + 1) (n + 1) | None -> n in
  go 0 0

let%test
    "every layout, a quiz, a table, a box, columns, a picture and notes write a package PowerPoint \
     opens [budget 400ms: the PresentationML schemas compiled once, Lora deflated]" =
  let pptx, _, _ = written () in
  check ~rule:Deck_rules.package ~file:"Fire Safety.pptx" pptx = []

let%test "the same deck is the same bytes" =
  let a, b, _ = written () in
  a = b

let%test "the key fragments: fonts, six layouts, a notes page a slide, the quiz and its answer" =
  let pptx, _, _ = written () in
  let has = Text.contains in
  let pres = part pptx "ppt/presentation.xml" and types = part pptx "[Content_Types].xml" in
  let mixed = part pptx "ppt/slides/slide5.xml" in
  has pres
    {|<p:embeddedFontLst><p:embeddedFont><p:font typeface="Lora"/><p:regular r:id="rId15"/><p:bold r:id="rId16"/><p:italic r:id="rId17"/><p:boldItalic r:id="rId18"/></p:embeddedFont></p:embeddedFontLst>|}
  && has pres {|embedTrueTypeFonts="1"|}
  && has pres {|<p:notesSz cx="7560000" cy="10692000"/>|}
  && count types "slideLayout+xml" = 6
  && count types "notesSlide+xml" = 8
  && has (part pptx "ppt/slides/slide4.xml") {|<a:buAutoNum type="alphaUcPeriod"/>|}
  && has (part pptx "ppt/notesSlides/notesSlide4.xml") {|<a:t>Answer: B</a:t>|}
  (* Mixed slides: text boxes carry their sizes and bullets. *)
  && has mixed {|<p:cNvSpPr txBox="1"/>|}
  && has mixed {|<a:buFont typeface="+mn-lt"/><a:buChar char="•"/>|}
  && has mixed {|sz="2300"|}
  (* Links kept in table cells and notes. *)
  && has mixed {|<a:latin typeface="+mn-lt"/><a:hlinkClick r:id="rId3"/>|}
  && has
       (part pptx "ppt/notesSlides/_rels/notesSlide3.xml.rels")
       {|Target="https://example.org/a?b=1&amp;c=2" TargetMode="External"|}
  && has mixed {|<a:lnT w="9525"|}
  && has (part pptx "ppt/slides/slide7.xml") {|descr="Plan &#34;A&#34;"|}
  && has (part pptx "ppt/slides/slide7.xml") {|<a:off x="2225162" y="1896669"/>|}
  && String.length (part pptx "ppt/fonts/font1.fntdata") = 132188 + 172
  && Text.contains
       (part pptx "ppt/slides/slide1.xml")
       {|<a:solidFill><a:schemeClr val="tx1"/></a:solidFill><a:highlight>|}

let%test "the answer is named in the deck's language" =
  answer_label "de-AT" = "Antwort"
  && answer_label "pl" = "Odpowiedź"
  && answer_label "xx" = "Answer"

let%test
    "a part out of schema order, a missing layout, a slide without notes and a broken face are \
     each reported [budget 400ms: the schemas]" =
  let pptx, _, _ = written () in
  let broken =
    match Zip.read pptx with
    | Ok hs ->
        Zip.pack ~date:(2026, 1, 1)
          (List.filter_map
             (fun (h : Zip.header) ->
               let d = Result.get_ok (Zip.contents h) in
               match h.name with
               | "ppt/slides/slide3.xml" ->
                   Some
                     (Zip.File
                        (h.name, Text.replace_all d ~sub:"<p:spPr/>" ~by:"<p:spPr/><p:nvSpPr/>"))
               | "ppt/slides/_rels/slide1.xml.rels" ->
                   Some
                     (Zip.File
                        (h.name, Text.replace_all d ~sub:"slideLayout1.xml" ~by:"slideLayout9.xml"))
               | "ppt/slides/_rels/slide2.xml.rels" ->
                   Some
                     (Zip.File
                        ( h.name,
                          Text.replace_all d ~sub:"/notesSlide\" Target" ~by:"/image\" Target" ))
               | "ppt/slideLayouts/_rels/slideLayout2.xml.rels" ->
                   Some
                     (Zip.File (h.name, Text.replace_all d ~sub:"slideMaster1" ~by:"slideMaster2"))
               | "ppt/fonts/font2.fntdata" -> Some (Zip.File (h.name, "garbage" ^ d))
               | _ -> Some (Zip.File (h.name, d)))
             hs)
    | Error e -> failwith e
  in
  let found =
    List.map
      (fun (d : Diagnostic.t) -> d.message)
      (check ~rule:Deck_rules.package ~file:"b.pptx" broken)
  in
  let any s = List.exists (fun m -> Text.contains m s) found in
  any "ppt/slides/slide3.xml line"
  && any "ppt/slideLayouts/slideLayout2.xml is not on a slide master"
  && any "points at ../slideLayouts/slideLayout9.xml"
  && any "ppt/slides/slide2.xml has no notes page"
  && any "ppt/fonts/font2.fntdata is no Embedded OpenType font"
  && any "points at ../slideMasters/slideMaster2.xml"

(* Every <a:off x y> and <a:ext cx cy> of a part, in pt, in order. *)
let%fixture offsets xml =
  let rec go from acc =
    match Text.find ~from xml "<a:off x=\"" with
    | None -> List.rev acc
    | Some i ->
        let num k =
          let j = String.index_from xml k '"' in
          (float_of_string (String.sub xml k (j - k)) /. 12700., j)
        in
        let x, j = num (i + 10) in
        let y, j = num (j + 5) in
        let cx, j = num (j + 14) in
        let cy, j = num (j + 6) in
        go j ((x, y, cx, cy) :: acc)
  in
  go 0 []

let%test
    "a content slide with text, a table, a box and text after it stands where the print set each \
     piece" =
  let pptx, _, geometry = written () in
  let d = (ctx ()).design in
  let pieces = Fit.pieces geometry 5 in
  let at i = (List.find (fun (p : Fit.piece) -> p.block = i) pieces).box in
  let close a b = Float.abs (a -. b) <= 0.5 in
  (* Shapes in order: title (no offset), text, table, note, note bar, text. *)
  match offsets (part pptx "ppt/slides/slide5.xml") with
  | [
   _group; (tx, ty, tw, th); (gx, gy, gw, gh); (nx, ny, nw, nh); (bx, by, bw, _); (ax, ay, _, ah);
  ] ->
      let text = at 0 and tbl = at 1 and note = at 2 and after = at 3 in
      let table_rows = (List.find (fun (p : Fit.piece) -> p.block = 1) pieces).rows in
      close tx (text.x -. d.pad)
      && close ty (text.y -. d.pad)
      && close tw (text.w +. (2. *. d.pad))
      && close th (text.h +. (2. *. d.pad))
      && close gx tbl.x && close gy tbl.y && close gw tbl.w && close gh tbl.h
      && List.length table_rows = 3
      && close nx note.x && close ny note.y && close nw note.w && close nh note.h && close bx note.x
      && close by note.y && close bw 4.5
      && close ax (after.x -. d.pad)
      && close ay (after.y -. d.pad)
      (* The print stacks them downwards inside the body box. *)
      && text.y < tbl.y
      && tbl.y +. tbl.h < note.y
      && note.y +. note.h < after.y
      && after.y +. after.h <= d.body_box.y +. d.body_box.h
      && ah > 0.
  | _ -> false
