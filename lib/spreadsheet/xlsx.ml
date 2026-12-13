open Lfm_base
module L = Layout

type palette = {
  accent : string;
  ink : string;
  input : string;
  heading : string;
  heading_ink : string;
  muted : string;
  line : string;
}

let mix hex white =
  match int_of_string_opt ("0x" ^ String.sub hex 1 6) with
  | Some v when String.length hex = 7 ->
      let ch shift =
        let c = float ((v lsr shift) land 0xff) in
        int_of_float (c +. ((255. -. c) *. white) +. 0.5)
      in
      Printf.sprintf "#%02X%02X%02X" (ch 16) (ch 8) (ch 0)
  | _ -> "#F3F4F6"

let palette accent =
  let accent = if accent = "" then "#2F5D50" else String.uppercase_ascii accent in
  {
    accent;
    ink = "#1F2328";
    input = mix accent 0.90;
    heading = accent;
    heading_ink = "#FFFFFF";
    muted = "#6B7280";
    line = mix accent 0.82;
  }

let chart_colors =
  [|
    "#E07A5F";
    "#81B29A";
    "#F2CC8F";
    "#3D405B";
    "#9C6644";
    "#6D597A";
    "#B56576";
    "#457B9D";
    "#A8DADC";
    "#E9C46A";
  |]

let slice_color pal row =
  if row = 0 then pal.accent else chart_colors.((row - 1) mod Array.length chart_colors)

(* Colours as SpreadsheetML (ARGB) and DrawingML (RGB) write them. *)
let argb hex = "FF" ^ String.uppercase_ascii (String.sub hex 1 6)
let rgb hex = String.uppercase_ascii (String.sub hex 1 6)

type formula_cell = {
  sheet : string;
  cell : string;
  formula : string;
  value : Value.t;
  volatile : bool;
}

type t = { parts : (string * string) list; formulas : formula_cell list }

let list_sheet = "Lists"
let esc = Xml.escape
let decl = {|<?xml version="1.0" encoding="UTF-8" standalone="yes"?>|} ^ "\n"
let ns_main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
let ns_r = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
let ns_rel = "http://schemas.openxmlformats.org/package/2006/relationships"
let ns_a = "http://schemas.openxmlformats.org/drawingml/2006/main"
let ns_c = "http://schemas.openxmlformats.org/drawingml/2006/chart"
let ns_xdr = "http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing"
let rel_type t = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/" ^ t

(* ── Styles: one cell format per type, style and rule, ids in a stable sorted order ── *)

type font = { bold : bool; italic : bool; size : int; color : string }
type border = No_border | Top_medium of string | Bottom_thin of string

type xf = {
  numfmt : int;
  font : font;
  fill : string option;
  border : border;
  horizontal : string option;
  wrap : bool;
}

let money_id = 164
let date_id = 165

let xf_of pal (typ, style, ruled) =
  let base =
    {
      numfmt = (match typ with "money" -> money_id | "percent" -> 9 | "date" -> date_id | _ -> 0);
      font = { bold = false; italic = false; size = 10; color = pal.ink };
      fill = None;
      border = No_border;
      horizontal = None;
      wrap = false;
    }
  in
  let x =
    match style with
    | "title" -> { base with font = { base.font with size = 16; bold = true; color = pal.accent } }
    | "heading" ->
        {
          base with
          font = { base.font with bold = true; color = pal.heading_ink };
          fill = Some pal.heading;
          wrap = true;
          horizontal =
            (match typ with "money" | "number" | "percent" | "date" -> Some "right" | _ -> None);
        }
    | "label" -> { base with font = { base.font with bold = true } }
    | "input" -> { base with fill = Some pal.input }
    | "note" ->
        { base with font = { base.font with italic = true; color = pal.muted }; wrap = true }
    | "total" -> { base with font = { base.font with bold = true }; border = Top_medium pal.accent }
    | _ -> base
  in
  (* Table rows get a hairline: Excel prints no gridlines through filled cells, and every app shows
     a border. *)
  if ruled && x.border = No_border then { x with border = Bottom_thin pal.line } else x

type styles = {
  ids : (string * string * bool, int) Hashtbl.t;
  xml : string;
  mark_ids : (string * int) list;  (** Highlight style to dxf id. *)
}

let default_font pal = { bold = false; italic = false; size = 10; color = pal.ink }

let marks =
  [
    ("good", ("#166534", "#DCFCE7"));
    ("bad", ("#B91C1C", "#FEE2E2"));
    ("warn", ("#92400E", "#FEF3C7"));
    ("muted", ("#6B7280", ""));
  ]

let uniq l = List.sort_uniq compare l

let styles pal ~money ~date keys =
  let keys = uniq keys in
  let xfs = List.map (fun k -> (k, xf_of pal k)) keys in
  let fonts =
    default_font pal
    :: List.filter (( <> ) (default_font pal)) (uniq (List.map (fun (_, x) -> x.font) xfs))
  in
  let fills = uniq (List.filter_map (fun (_, x) -> x.fill) xfs) in
  let borders = uniq (List.filter (( <> ) No_border) (List.map (fun (_, x) -> x.border) xfs)) in
  let index l x =
    let rec go i = function [] -> 0 | y :: r -> if y = x then i else go (i + 1) r in
    go 0 l
  in
  let b = Buffer.create 4096 in
  let add = Buffer.add_string b in
  add decl;
  add ({|<styleSheet xmlns="|} ^ ns_main ^ {|">|});
  (* CT_Stylesheet: numFmts, fonts, fills, borders, cellStyleXfs, cellXfs, cellStyles, dxfs,
     tableStyles, colors, extLst. *)
  add
    (Printf.sprintf
       {|<numFmts count="2"><numFmt numFmtId="%d" formatCode="%s"/><numFmt numFmtId="%d" formatCode="%s"/></numFmts>|}
       money_id (esc money) date_id (esc date));
  (* CT_Font's children in the order Excel writes and requires: b, i, strike, condense, extend,
     outline, shadow, u, vertAlign, sz, color, name, family, charset, scheme. *)
  let font f =
    (if f.bold then "<b/>" else "")
    ^ (if f.italic then "<i/>" else "")
    ^ Printf.sprintf {|<sz val="%d"/><color rgb="%s"/><name val="Arial"/><family val="2"/>|} f.size
        (argb f.color)
  in
  add (Printf.sprintf {|<fonts count="%d">|} (List.length fonts));
  List.iter (fun f -> add ("<font>" ^ font f ^ "</font>")) fonts;
  add "</fonts>";
  (* The first two fills are reserved: none and gray125. *)
  add (Printf.sprintf {|<fills count="%d">|} (2 + List.length fills));
  add
    {|<fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>|};
  List.iter
    (fun c ->
      add
        (Printf.sprintf
           {|<fill><patternFill patternType="solid"><fgColor rgb="%s"/><bgColor indexed="64"/></patternFill></fill>|}
           (argb c)))
    fills;
  add "</fills>";
  (* CT_Border: left, right, top, bottom, diagonal. *)
  add (Printf.sprintf {|<borders count="%d">|} (1 + List.length borders));
  add "<border><left/><right/><top/><bottom/><diagonal/></border>";
  List.iter
    (function
      | Top_medium c ->
          add
            (Printf.sprintf
               {|<border><left/><right/><top style="medium"><color rgb="%s"/></top><bottom/><diagonal/></border>|}
               (argb c))
      | Bottom_thin c ->
          add
            (Printf.sprintf
               {|<border><left/><right/><top/><bottom style="thin"><color rgb="%s"/></bottom><diagonal/></border>|}
               (argb c))
      | No_border -> ())
    borders;
  add "</borders>";
  add
    {|<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>|};
  add (Printf.sprintf {|<cellXfs count="%d">|} (1 + List.length xfs));
  add {|<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>|};
  let ids = Hashtbl.create 32 in
  List.iteri
    (fun i (k, x) ->
      Hashtbl.replace ids k (i + 1);
      let fill = match x.fill with Some c -> 2 + index fills c | None -> 0 in
      let border = if x.border = No_border then 0 else 1 + index borders x.border in
      add
        (Printf.sprintf
           {|<xf numFmtId="%d" fontId="%d" fillId="%d" borderId="%d" xfId="0"%s applyFont="1"%s%s applyAlignment="1"><alignment%s vertical="center"%s/></xf>|}
           x.numfmt (index fonts x.font) fill border
           (if x.numfmt <> 0 then {| applyNumberFormat="1"|} else "")
           (if fill <> 0 then {| applyFill="1"|} else "")
           (if border <> 0 then {| applyBorder="1"|} else "")
           (match x.horizontal with Some h -> Printf.sprintf {| horizontal="%s"|} h | None -> "")
           (if x.wrap then {| wrapText="1"|} else "")))
    xfs;
  add "</cellXfs>";
  add {|<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>|};
  (* CT_Dxf: font, numFmt, fill, alignment, border. A dxf's solid fill is its background colour. *)
  add (Printf.sprintf {|<dxfs count="%d">|} (List.length marks));
  List.iter
    (fun (_, (ink, back)) ->
      add (Printf.sprintf {|<dxf><font><color rgb="%s"/></font>|} (argb ink));
      if back <> "" then
        add
          (Printf.sprintf
             {|<fill><patternFill patternType="solid"><bgColor rgb="%s"/></patternFill></fill>|}
             (argb back));
      add "</dxf>")
    marks;
  add "</dxfs>";
  add {|<tableStyles count="0"/></styleSheet>|};
  { ids; xml = Buffer.contents b; mark_ids = List.mapi (fun i (m, _) -> (m, i)) marks }

(* ── Shared strings, in order of first use ── *)

module Strings = Hashtbl.Make (String)

type sst = { table : int Strings.t; mutable order : string list; mutable count : int }

let sst () = { table = Strings.create 256; order = []; count = 0 }

let string_id s text =
  s.count <- s.count + 1;
  match Strings.find_opt s.table text with
  | Some i -> i
  | None ->
      let i = Strings.length s.table in
      Strings.replace s.table text i;
      s.order <- text :: s.order;
      i

(* A text as <t>, keeping its outer spaces when it has them. *)
let t_element t =
  let space = t <> "" && (Text.is_space t.[0] || Text.is_space t.[String.length t - 1]) in
  (if space then {|<t xml:space="preserve">|} else "<t>") ^ Xml.excel_text t ^ "</t>"

let sst_xml s =
  let b = Buffer.create 4096 in
  Buffer.add_string b decl;
  Buffer.add_string b
    (Printf.sprintf {|<sst xmlns="%s" count="%d" uniqueCount="%d">|} ns_main s.count
       (Strings.length s.table));
  List.iter
    (fun t ->
      Buffer.add_string b "<si>";
      Buffer.add_string b (t_element t);
      Buffer.add_string b "</si>")
    (List.rev s.order);
  Buffer.add_string b "</sst>";
  Buffer.contents b

(* ── Numbers as the file stores them: the shortest decimal that reads back exactly ── *)

let number f =
  if Float.is_integer f && Float.abs f < 1e15 then Ast.digits (int_of_float f)
  else Json.shortest_float f

(* ── Charts ── *)

let tx_small pal =
  Printf.sprintf
    {|<c:txPr><a:bodyPr/><a:lstStyle/><a:p><a:pPr><a:defRPr sz="900"><a:solidFill><a:srgbClr val="%s"/></a:solidFill></a:defRPr></a:pPr><a:endParaRPr lang="en-US"/></a:p></c:txPr>|}
    (rgb pal.muted)

let axis_line =
  {|<c:spPr><a:ln w="9525"><a:solidFill><a:srgbClr val="D9D9D9"/></a:solidFill></a:ln></c:spPr>|}

let chart_xml pal (ch : L.chart) ~cats ~vals ~labels ~values =
  let b = Buffer.create 4096 in
  let add = Buffer.add_string b in
  add decl;
  add (Printf.sprintf {|<c:chartSpace xmlns:c="%s" xmlns:a="%s" xmlns:r="%s">|} ns_c ns_a ns_r);
  (* CT_ChartSpace: date1904, lang, roundedCorners, …, chart, spPr, txPr, …, printSettings. *)
  add {|<c:date1904 val="0"/><c:lang val="en-US"/><c:roundedCorners val="0"/><c:chart>|};
  (* CT_Chart: title, autoTitleDeleted, …, plotArea, legend, plotVisOnly, dispBlanksAs. *)
  add
    (Printf.sprintf
       {|<c:title><c:tx><c:rich><a:bodyPr/><a:lstStyle/><a:p><a:pPr><a:defRPr sz="1100" b="1"/></a:pPr><a:r><a:rPr lang="en-US" sz="1100" b="1"><a:solidFill><a:srgbClr val="%s"/></a:solidFill></a:rPr><a:t>%s</a:t></a:r></a:p></c:rich></c:tx><c:overlay val="0"/></c:title><c:autoTitleDeleted val="0"/>|}
       (rgb pal.ink) (esc ch.title));
  add "<c:plotArea><c:layout/>";
  let pie = ch.ctype = "pie" || ch.ctype = "doughnut" in
  let n = List.length labels in
  let cat =
    let b = Buffer.create 256 in
    Buffer.add_string b
      (Printf.sprintf {|<c:cat><c:strRef><c:f>%s</c:f><c:strCache><c:ptCount val="%d"/>|} (esc cats)
         n);
    List.iteri
      (fun i l ->
        if l <> "" then
          Buffer.add_string b (Printf.sprintf {|<c:pt idx="%d"><c:v>%s</c:v></c:pt>|} i (esc l)))
      labels;
    Buffer.add_string b "</c:strCache></c:strRef></c:cat>";
    Buffer.contents b
  in
  let value =
    let b = Buffer.create 256 in
    Buffer.add_string b
      (Printf.sprintf
         {|<c:val><c:numRef><c:f>%s</c:f><c:numCache><c:formatCode>General</c:formatCode><c:ptCount val="%d"/>|}
         (esc vals) n);
    List.iteri
      (fun i v ->
        match v with
        | Some f ->
            Buffer.add_string b
              (Printf.sprintf {|<c:pt idx="%d"><c:v>%s</c:v></c:pt>|} i (number f))
        | None -> ())
      values;
    Buffer.add_string b "</c:numCache></c:numRef></c:val>";
    Buffer.contents b
  in
  let head =
    Printf.sprintf {|<c:idx val="0"/><c:order val="0"/><c:tx><c:v>%s</c:v></c:tx>|} (esc ch.title)
  in
  let fill = Printf.sprintf {|<a:solidFill><a:srgbClr val="%s"/></a:solidFill>|} (rgb pal.accent) in
  (match ch.ctype with
  | "pie" | "doughnut" ->
      (* CT_PieChart / CT_DoughnutChart: varyColors, ser, dLbls, firstSliceAng, holeSize. CT_PieSer:
         idx, order, tx, spPr, explosion, dPt, dLbls, cat, val. *)
      add (Printf.sprintf {|<c:%sChart><c:varyColors val="1"/><c:ser>|} ch.ctype);
      add head;
      for i = 0 to n - 1 do
        add
          (Printf.sprintf
             {|<c:dPt><c:idx val="%d"/><c:bubble3D val="0"/><c:spPr><a:solidFill><a:srgbClr val="%s"/></a:solidFill><a:ln w="12700"><a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill></a:ln></c:spPr></c:dPt>|}
             i
             (rgb (slice_color pal i)))
      done;
      add cat;
      add value;
      add {|</c:ser><c:firstSliceAng val="0"/>|};
      (* The preview's ring, not Excel's thin default. *)
      if ch.ctype = "doughnut" then add {|<c:holeSize val="55"/>|};
      add (Printf.sprintf "</c:%sChart>" ch.ctype)
  | "line" ->
      (* CT_LineChart: grouping, varyColors, ser, dLbls, …, marker, axId. CT_LineSer: idx, order,
         tx, spPr, marker, dPt, dLbls, trendline, errBars, cat, val, smooth. *)
      add {|<c:lineChart><c:grouping val="standard"/><c:varyColors val="0"/><c:ser>|};
      add head;
      add
        (Printf.sprintf
           {|<c:spPr><a:ln w="28575" cap="rnd">%s</a:ln></c:spPr><c:marker><c:symbol val="none"/></c:marker>|}
           fill);
      add cat;
      add value;
      add
        {|<c:smooth val="0"/></c:ser><c:marker val="1"/><c:axId val="100000000"/><c:axId val="100000001"/></c:lineChart>|}
  | _ ->
      (* CT_BarChart: barDir, grouping, varyColors, ser, dLbls, gapWidth, overlap, serLines, axId.
         CT_BarSer: idx, order, tx, spPr, invertIfNegative, pictureOptions, dPt, dLbls, trendline,
         errBars, cat, val, shape. *)
      add
        (Printf.sprintf
           {|<c:barChart><c:barDir val="%s"/><c:grouping val="clustered"/><c:varyColors val="0"/><c:ser>|}
           (if ch.ctype = "bar" then "bar" else "col"));
      add head;
      add (Printf.sprintf {|<c:spPr>%s</c:spPr><c:invertIfNegative val="0"/>|} fill);
      add cat;
      add value;
      add
        {|</c:ser><c:gapWidth val="60"/><c:axId val="100000000"/><c:axId val="100000001"/></c:barChart>|});
  if not pie then begin
    let bar = ch.ctype = "bar" in
    (* CT_CatAx: axId, scaling, delete, axPos, majorGridlines, minorGridlines, title, numFmt,
       majorTickMark, minorTickMark, tickLblPos, spPr, txPr, crossAx, crosses, auto, lblAlgn,
       lblOffset, noMultiLvlLbl. A bar chart lists the first row on top, as the table reads. *)
    add
      (Printf.sprintf
         {|<c:catAx><c:axId val="100000000"/><c:scaling><c:orientation val="%s"/></c:scaling><c:delete val="0"/><c:axPos val="%s"/><c:numFmt formatCode="General" sourceLinked="1"/><c:majorTickMark val="none"/><c:minorTickMark val="none"/><c:tickLblPos val="nextTo"/>%s%s<c:crossAx val="100000001"/><c:crosses val="autoZero"/><c:auto val="1"/><c:lblAlgn val="ctr"/><c:lblOffset val="100"/><c:noMultiLvlLbl val="0"/></c:catAx>|}
         (if bar then "maxMin" else "minMax")
         (if bar then "l" else "b")
         axis_line (tx_small pal));
    (* CT_ValAx: axId, scaling, delete, axPos, majorGridlines, …, numFmt, majorTickMark,
       minorTickMark, tickLblPos, spPr, txPr, crossAx, crosses, crossBetween. *)
    add
      (Printf.sprintf
         {|<c:valAx><c:axId val="100000001"/><c:scaling><c:orientation val="minMax"/></c:scaling><c:delete val="0"/><c:axPos val="%s"/><c:majorGridlines>%s</c:majorGridlines><c:numFmt formatCode="General" sourceLinked="1"/><c:majorTickMark val="none"/><c:minorTickMark val="none"/><c:tickLblPos val="nextTo"/><c:spPr><a:ln><a:noFill/></a:ln></c:spPr>%s<c:crossAx val="100000000"/><c:crosses val="%s"/><c:crossBetween val="between"/></c:valAx>|}
         (if bar then "b" else "l")
         axis_line (tx_small pal)
         (if bar then "max" else "autoZero"))
  end;
  add {|<c:spPr><a:noFill/><a:ln><a:noFill/></a:ln></c:spPr></c:plotArea>|};
  if pie then
    add
      (Printf.sprintf {|<c:legend><c:legendPos val="r"/><c:overlay val="0"/>%s</c:legend>|}
         (tx_small pal));
  add {|<c:plotVisOnly val="1"/><c:dispBlanksAs val="gap"/></c:chart>|};
  add
    {|<c:spPr><a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill><a:ln><a:noFill/></a:ln></c:spPr></c:chartSpace>|};
  Buffer.contents b

(* ── The theme: Office's colours with Arial, so cells a buyer adds outside the styled ranges look
   like the rest ── *)

let theme =
  decl
  ^ {|<a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="lfm"><a:themeElements><a:clrScheme name="lfm"><a:dk1><a:srgbClr val="1F2328"/></a:dk1><a:lt1><a:srgbClr val="FFFFFF"/></a:lt1><a:dk2><a:srgbClr val="44546A"/></a:dk2><a:lt2><a:srgbClr val="E7E6E6"/></a:lt2><a:accent1><a:srgbClr val="4472C4"/></a:accent1><a:accent2><a:srgbClr val="ED7D31"/></a:accent2><a:accent3><a:srgbClr val="A5A5A5"/></a:accent3><a:accent4><a:srgbClr val="FFC000"/></a:accent4><a:accent5><a:srgbClr val="5B9BD5"/></a:accent5><a:accent6><a:srgbClr val="70AD47"/></a:accent6><a:hlink><a:srgbClr val="0563C1"/></a:hlink><a:folHlink><a:srgbClr val="954F72"/></a:folHlink></a:clrScheme><a:fontScheme name="lfm"><a:majorFont><a:latin typeface="Arial"/><a:ea typeface=""/><a:cs typeface=""/></a:majorFont><a:minorFont><a:latin typeface="Arial"/><a:ea typeface=""/><a:cs typeface=""/></a:minorFont></a:fontScheme><a:fmtScheme name="lfm"><a:fillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:fillStyleLst><a:lnStyleLst><a:ln w="6350"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="12700"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="19050"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln></a:lnStyleLst><a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst><a:bgFillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:bgFillStyleLst></a:fmtScheme></a:themeElements><a:objectDefaults/><a:extraClrSchemeLst/></a:theme>|}

(* ── The workbook ── *)

let rels entries =
  let b = Buffer.create 512 in
  Buffer.add_string b decl;
  Buffer.add_string b (Printf.sprintf {|<Relationships xmlns="%s">|} ns_rel);
  List.iter
    (fun (id, typ, target) ->
      Buffer.add_string b
        (Printf.sprintf {|<Relationship Id="%s" Type="%s" Target="%s"/>|} id typ (esc target)))
    entries;
  Buffer.add_string b "</Relationships>";
  Buffer.contents b

let quoted sheet = "'" ^ Text.replace_all sheet ~sub:"'" ~by:"''" ^ "'"

let ops =
  [
    ("<", "lessThan");
    (">", "greaterThan");
    ("<=", "lessThanOrEqual");
    (">=", "greaterThanOrEqual");
    ("=", "equal");
    ("<>", "notEqual");
  ]

(* A dropdown list inline when Excel takes it so: at most 255 characters, no item with a comma or a
   quote (Excel's repair prompt answers both). *)
let inline_list values =
  let f = "\"" ^ String.concat "," values ^ "\"" in
  if
    values <> []
    && Utf8.length f <= 255
    && List.for_all (fun v -> not (String.contains v ',' || String.contains v '"')) values
  then Some f
  else None

(* What an input refuses: a dropdown's list (formula1), a number or a date, or nothing (a prompt
   only). *)
type accepts = List of string | Decimal | Date | Anything
type validation = { vref : string; accepts : accepts; prompt : string }

(* The bounds of a number or date validation: any finite number Excel stores, any date from
   1900-01-01 to 9999-12-31. *)
let bounds = function
  | Decimal -> Some ("-9.99999999999999E+307", "9.99999999999999E+307")
  | Date -> Some ("1", "2958465")
  | List _ | Anything -> None

let write ~created pal (fill : Fill.t) =
  let ed = fill.layout in
  let sheets = ed.sheets in
  (* Every style the workbook uses, so ids are stable for the same input. *)
  let key (sp : L.spec) = (sp.typ, sp.style, sp.ruled) in
  let keys =
    (* Specs are shared by a table column's rows: each looked at once. *)
    let seen = Hashtbl.create 64 in
    List.iter
      (fun (l : L.sheet) ->
        L.Cells.iter (fun _ (sp : L.spec) -> Hashtbl.replace seen (key sp) ()) l.cells)
      sheets;
    Hashtbl.fold (fun k () acc -> k :: acc) seen []
  in
  let money = Option.value ~default:"#,##0.00" (Locale.money_format ed.edition.currency) in
  let date = Locale.date_format ~language:ed.edition.language ~currency:ed.edition.currency in
  let st = styles pal ~money ~date (("text", "", false) :: keys) in
  let style_of sp = Hashtbl.find st.ids (key sp) in
  let strings = sst () in
  let formulas = ref [] in
  (* The hidden list sheet: dropdown choices too long or too odd to write inline, one column each. *)
  let taken = List.map (fun (l : L.sheet) -> String.lowercase_ascii l.name) sheets in
  let lists_name =
    let rec pick k =
      let n = if k = 1 then list_sheet else Printf.sprintf "%s %d" list_sheet k in
      if List.mem (String.lowercase_ascii n) taken then pick (k + 1) else n
    in
    pick 1
  in
  let lists = ref [] in
  let list_range values =
    let k = List.length !lists + 1 in
    lists := values :: !lists;
    let col = Ast.column_name k in
    Printf.sprintf "%s!$%s$1:$%s$%d" (Print.quote_sheet lists_name) col col (List.length values)
  in
  let parts = ref [] in
  let part name body = parts := (name, body) :: !parts in
  let overrides = ref [] in
  let override name typ = overrides := (name, typ) :: !overrides in
  let ct t = "application/vnd.openxmlformats-officedocument." ^ t in
  let comments_n = ref 0 and drawings_n = ref 0 and charts_n = ref 0 in
  let sheet_xml index (l : L.sheet) =
    (* About 90 bytes a cell: the buffer is not copied as it grows. *)
    let b = Buffer.create (4096 + (96 * L.Cells.length l.cells)) in
    let add = Buffer.add_string b in
    let sheet_rels = ref [] in
    let rel typ target =
      let id = Printf.sprintf "rId%d" (List.length !sheet_rels + 1) in
      sheet_rels := (id, rel_type typ, target) :: !sheet_rels;
      id
    in
    let positions =
      List.sort
        (fun ((c1 : int), (r1 : int)) (c2, r2) ->
          if r1 <> r2 then Int.compare r1 r2 else Int.compare c1 c2)
        (L.Cells.fold (fun p _ acc -> p :: acc) l.cells [])
    in
    let min_c = ref max_int and min_r = ref max_int and max_c = ref 0 and max_r = ref 0 in
    List.iter
      (fun (c, r) ->
        min_c := Int.min !min_c c;
        min_r := Int.min !min_r r;
        max_c := Int.max !max_c c;
        max_r := Int.max !max_r r)
      positions;
    let dimension =
      if positions = [] then "A1"
      else if (!min_c, !min_r) = (!max_c, !max_r) then Ast.cell_name !min_c !min_r
      else Ast.cell_name !min_c !min_r ^ ":" ^ Ast.cell_name !max_c !max_r
    in
    add decl;
    add (Printf.sprintf {|<worksheet xmlns="%s" xmlns:r="%s">|} ns_main ns_r);
    (* CT_Worksheet: sheetPr, dimension, sheetViews, sheetFormatPr, cols, sheetData, …, mergeCells,
       …, conditionalFormatting, dataValidations, …, pageMargins, pageSetup, headerFooter, …,
       drawing, legacyDrawing. *)
    add {|<sheetPr><pageSetUpPr fitToPage="1"/></sheetPr>|};
    add (Printf.sprintf {|<dimension ref="%s"/>|} dimension);
    add
      (Printf.sprintf {|<sheetViews><sheetView%s%s workbookViewId="0">|}
         (if l.table = None then {| showGridLines="0"|} else "")
         (if index = 0 then {| tabSelected="1"|} else ""));
    if l.freeze > 0 then
      add
        (Printf.sprintf
           {|<pane ySplit="%d" topLeftCell="A%d" activePane="bottomLeft" state="frozen"/><selection pane="bottomLeft" activeCell="A%d" sqref="A%d"/>|}
           l.freeze (l.freeze + 1) (l.freeze + 1) (l.freeze + 1));
    add "</sheetView></sheetViews>";
    add {|<sheetFormatPr defaultRowHeight="12.75"/>|};
    (* Columns of the same width side by side share one entry. *)
    if l.widths <> [] then begin
      add "<cols>";
      let rec spans = function
        | [] -> []
        | (c, w) :: rest -> (
            match spans rest with
            | (c2, last, w2) :: more when c2 = c + 1 && w2 = w -> (c, last, w) :: more
            | s -> (c, c, w) :: s)
      in
      List.iter
        (fun (first, last, w) ->
          add
            (Printf.sprintf {|<col min="%d" max="%d" width="%s" customWidth="1"/>|} first last
               (number w)))
        (spans l.widths);
      add "</cols>"
    end;
    add "<sheetData>";
    let row = ref 0 in
    let merges = ref [] and comments = ref [] in
    (* The hot loop: thousands of cells, so no Printf, one style lookup per shared spec. A table
       column's rows share one spec, and rows are written across the columns: each column keeps
       its last spec and style. *)
    let col_spec = Array.make (!max_c + 1) None and col_style = Array.make (!max_c + 1) 0 in
    let columns = Array.init (!max_c + 1) (fun c -> if c = 0 then "" else Ast.column_name c) in
    List.iter
      (fun ((c, r) as p) ->
        let sp = L.Cells.find l.cells p in
        let rs = Ast.digits r in
        if r <> !row then begin
          if !row > 0 then add "</row>";
          add {|<row r="|};
          add rs;
          add {|">|};
          row := r
        end;
        let s =
          match Array.unsafe_get col_spec c with
          | Some x when x == sp -> Array.unsafe_get col_style c
          | _ ->
              let s = style_of sp in
              col_spec.(c) <- Some sp;
              col_style.(c) <- s;
              s
        in
        let open_c t =
          add {|<c r="|};
          add columns.(c);
          add rs;
          add {|" s="|};
          add (Ast.digits s);
          add "\"";
          add t;
          add ">"
        in
        (match sp.formula with
        | Some n ->
            let v = Book.value fill.book l.name c r in
            let text = Print.formula ~row:r n in
            formulas :=
              {
                sheet = l.name;
                cell = columns.(c) ^ rs;
                formula = text;
                value = v;
                volatile = Book.volatile fill.book l.name c r;
              }
              :: !formulas;
            let typ, cached =
              match v with
              | Value.Number f -> ("", number f)
              | Logical x -> ({| t="b"|}, if x then "1" else "0")
              | Error e -> ({| t="e"|}, Value.code e)
              | Text t -> ({| t="str"|}, Xml.excel_text t)
              | Blank -> ("", "0")
              | Array _ -> ({| t="e"|}, "#VALUE!")
            in
            open_c typ;
            add "<f>";
            Xml.add_escaped b text;
            add "</f><v>";
            add cached;
            add "</v></c>"
        | None -> (
            let input = if sp.input then Fill.Key.find_opt fill.inputs (l.name, c, r) else None in
            match input with
            | Some (Value.Number f) ->
                open_c "";
                add "<v>";
                add (number f);
                add "</v></c>"
            | Some (Text t) ->
                open_c {| t="s"|};
                add "<v>";
                add (Ast.digits (string_id strings t));
                add "</v></c>"
            | Some (Logical x) ->
                open_c {| t="b"|};
                add (if x then "<v>1</v></c>" else "<v>0</v></c>")
            | _ ->
                if sp.text <> "" then (
                  open_c {| t="s"|};
                  add "<v>";
                  add (Ast.digits (string_id strings sp.text));
                  add "</v></c>")
                else (
                  add {|<c r="|};
                  add columns.(c);
                  add rs;
                  add {|" s="|};
                  add (Ast.digits s);
                  add {|"/>|})));
        if sp.merge > 0 then
          merges := (Ast.cell_name c r ^ ":" ^ Ast.cell_name (c + sp.merge) r) :: !merges;
        if sp.note <> "" && sp.style = "heading" then comments := (c, r, sp.note) :: !comments)
      positions;
    if !row > 0 then add "</row>";
    add "</sheetData>";
    if !merges <> [] then begin
      add (Printf.sprintf {|<mergeCells count="%d">|} (List.length !merges));
      List.iter (fun m -> add (Printf.sprintf {|<mergeCell ref="%s"/>|} m)) (List.rev !merges);
      add "</mergeCells>"
    end;
    (* Highlights and validation: a table's per column over its rows, other cells one by one. *)
    let ranges =
      match l.table with
      | Some t ->
          List.mapi
            (fun c _ ->
              let col = Ast.column_name (c + 1) in
              ( Printf.sprintf "%s%d:%s%d" col t.first col t.last,
                t.first,
                L.Cells.find l.cells (c + 1, t.first) ))
            t.columns
      | None ->
          List.map (fun ((c, r) as p) -> (Ast.cell_name c r, r, L.Cells.find l.cells p)) positions
    in
    let priority = ref 0 in
    List.iter
      (fun (sqref, first, (sp : L.spec)) ->
        let rules =
          List.filter_map
            (fun (m : L.mark) ->
              let dxf = List.assoc m.mstyle st.mark_ids in
              match m.cond with
              | Some cond ->
                  (* Relative to the range's first cell, without =: never empty, which Excel answers
                     with its repair prompt. *)
                  let f = Print.formula ~row:first cond in
                  if f = "" then None
                  else (
                    incr priority;
                    Some
                      (Printf.sprintf
                         {|<cfRule type="expression" dxfId="%d" priority="%d"><formula>%s</formula></cfRule>|}
                         dxf !priority (esc f)))
              | None when m.op <> "" ->
                  incr priority;
                  Some
                    (Printf.sprintf
                       {|<cfRule type="cellIs" dxfId="%d" priority="%d" operator="%s"><formula>%s</formula></cfRule>|}
                       dxf !priority (List.assoc m.op ops) (number m.value))
              | None -> None)
            sp.marks
        in
        if rules <> [] then
          add
            (Printf.sprintf {|<conditionalFormatting sqref="%s">%s</conditionalFormatting>|} sqref
               (String.concat "" rules)))
      ranges;
    (* Every input says what it takes: a dropdown its list, a number, money, percent or date input
       refuses text (which would turn a total into #VALUE!), a note shows as its prompt. Inputs
       that take the same are one validation over all their cells: a table column is one range. *)
    let validations =
      List.filter_map
        (fun (sqref, _, (sp : L.spec)) ->
          if not sp.input then None
          else
            let is_list = sp.typ = "enum" && (sp.values <> [] || sp.from <> "") in
            let accepts =
              if is_list then
                List
                  (if sp.from <> "" then sp.from
                   else
                     match inline_list sp.values with Some f -> f | None -> list_range sp.values)
              else
                match sp.typ with
                | "number" | "money" | "percent" -> Decimal
                | "date" -> Date
                | _ -> Anything
            in
            if accepts = Anything && sp.note = "" then None
            else Some { vref = sqref; accepts; prompt = sp.note })
        ranges
    in
    let validations =
      let groups = Hashtbl.create 16 in
      List.filter_map
        (fun v ->
          let k = (v.accepts, v.prompt) in
          match Hashtbl.find_opt groups k with
          | Some refs ->
              refs := v.vref :: !refs;
              None
          | None ->
              let refs = ref [ v.vref ] in
              Hashtbl.replace groups k refs;
              Some (k, refs))
        validations
      |> List.map (fun ((accepts, prompt), refs) ->
          { vref = String.concat " " (List.rev !refs); accepts; prompt })
    in
    if validations <> [] then begin
      add (Printf.sprintf {|<dataValidations count="%d">|} (List.length validations));
      let refusal kind = esc (Locale.refusal ~language:ed.edition.language kind) in
      List.iter
        (fun v ->
          (* A dropdown warns rather than refuses, so buyers can type a category of their own:
             refused own categories are a top complaint. A number or date input stops text: it is
             always a slip, and it would break every total it reaches. The note shows when the
             cell is selected. *)
          add "<dataValidation";
          (match v.accepts with
          | List _ -> add {| type="list" errorStyle="warning"|}
          | Decimal -> add {| type="decimal" errorStyle="stop"|}
          | Date -> add {| type="date" errorStyle="stop"|}
          | Anything -> ());
          add {| allowBlank="1"|};
          if v.prompt <> "" then add {| showInputMessage="1"|};
          if v.accepts <> Anything then add {| showErrorMessage="1"|};
          (match v.accepts with
          | Decimal -> add (Printf.sprintf {| error="%s"|} (refusal `Number))
          | Date -> add (Printf.sprintf {| error="%s"|} (refusal `Date))
          | List _ | Anything -> ());
          if v.prompt <> "" then add (Printf.sprintf {| prompt="%s"|} (esc v.prompt));
          add (Printf.sprintf {| sqref="%s">|} v.vref);
          (match (v.accepts, bounds v.accepts) with
          | List f, _ -> add (Printf.sprintf "<formula1>%s</formula1>" (esc f))
          | _, Some (lo, hi) ->
              add (Printf.sprintf "<formula1>%s</formula1><formula2>%s</formula2>" lo hi)
          | _, None -> ());
          add "</dataValidation>")
        validations;
      add "</dataValidations>"
    end;
    (* Printed one page wide on the edition's paper, wide sheets in landscape, the sheet's name and
       the page on every page. *)
    let width = List.fold_left (fun a (_, w) -> a +. w) 0. l.widths in
    add {|<pageMargins left="0.7" right="0.7" top="0.75" bottom="0.75" header="0.3" footer="0.3"/>|};
    add
      (Printf.sprintf
         {|<pageSetup paperSize="%d" fitToWidth="1" fitToHeight="0" orientation="%s"/>|}
         (Locale.paper ed.edition.currency)
         (if width > 110. then "landscape" else "portrait"));
    add
      {|<headerFooter><oddFooter>&amp;L&amp;8&amp;A&amp;R&amp;8&amp;P / &amp;N</oddFooter></headerFooter>|};
    (* Charts, anchored at their cell with their size. *)
    if l.charts <> [] then begin
      incr drawings_n;
      let dn = !drawings_n in
      let drawing_rels = ref [] in
      let d = Buffer.create 2048 in
      Buffer.add_string d decl;
      Buffer.add_string d (Printf.sprintf {|<xdr:wsDr xmlns:xdr="%s" xmlns:a="%s">|} ns_xdr ns_a);
      List.iteri
        (fun k (ch : L.chart) ->
          incr charts_n;
          let cn = !charts_n in
          let labels = ch.labels and values = ch.values in
          (* A chart of a table column shows the rows in use and a few spare: Excel keeps a slot
             for every row of the range, so 40 rows would crush a dozen bars. *)
          let labels, values =
            match Option.bind labels.sheet (Hashtbl.find_opt ed.by_name) with
            | Some ({ table = Some t; _ } as tl) ->
                let used = ref 0 in
                for r = t.first to t.last do
                  match Book.value fill.book tl.name labels.first.col r with
                  | Value.Blank -> ()
                  | v -> if Value.to_string v <> "" then used := r - t.first + 1
                done;
                let last = min t.last (t.first + !used + 4) in
                ( { labels with last = { labels.last with row = last } },
                  { values with last = { values.last with row = last } } )
            | _ -> (labels, values)
          in
          let rows = labels.last.row - labels.first.row + 1 in
          let read (a : Ast.area) i =
            let sheet = Option.value a.sheet ~default:l.name in
            Book.value fill.book sheet a.first.col (a.first.row + i)
          in
          let label_texts =
            List.init (max 0 rows) (fun i ->
                match read labels i with Value.Blank -> "" | v -> Value.to_string v)
          in
          let nums =
            List.init (max 0 rows) (fun i ->
                match read values i with Value.Number f -> Some f | _ -> None)
          in
          let w = if ch.width = 0 then 480 else ch.width in
          let h =
            if ch.height <> 0 then ch.height
            else if ch.ctype = "bar" then max 260 (70 + (20 * rows))
            else 300
          in
          part
            (Printf.sprintf "xl/charts/chart%d.xml" cn)
            (chart_xml pal ch ~cats:(Print.formula (Ast.Area labels))
               ~vals:(Print.formula (Ast.Area values)) ~labels:label_texts ~values:nums);
          override (Printf.sprintf "/xl/charts/chart%d.xml" cn) (ct "drawingml.chart+xml");
          let rid = Printf.sprintf "rId%d" (k + 1) in
          drawing_rels :=
            (rid, rel_type "chart", Printf.sprintf "../charts/chart%d.xml" cn) :: !drawing_rels;
          let c0, r0 = match L.parse_pos ch.at with Ok p -> p | Error _ -> (1, 1) in
          Buffer.add_string d
            (Printf.sprintf
               {|<xdr:oneCellAnchor><xdr:from><xdr:col>%d</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>%d</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:from><xdr:ext cx="%d" cy="%d"/><xdr:graphicFrame macro=""><xdr:nvGraphicFramePr><xdr:cNvPr id="%d" name="Chart %d" descr="%s"/><xdr:cNvGraphicFramePr/></xdr:nvGraphicFramePr><xdr:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/></xdr:xfrm><a:graphic><a:graphicData uri="%s"><c:chart xmlns:c="%s" xmlns:r="%s" r:id="%s"/></a:graphicData></a:graphic></xdr:graphicFrame><xdr:clientData/></xdr:oneCellAnchor>|}
               (c0 - 1) (r0 - 1) (w * 9525) (h * 9525) (k + 2) (k + 1) (esc ch.title) ns_c ns_c ns_r
               rid))
        l.charts;
      Buffer.add_string d "</xdr:wsDr>";
      part (Printf.sprintf "xl/drawings/drawing%d.xml" dn) (Buffer.contents d);
      part
        (Printf.sprintf "xl/drawings/_rels/drawing%d.xml.rels" dn)
        (rels (List.rev !drawing_rels));
      override (Printf.sprintf "/xl/drawings/drawing%d.xml" dn) (ct "drawing+xml");
      add
        (Printf.sprintf {|<drawing r:id="%s"/>|}
           (rel "drawing" (Printf.sprintf "../drawings/drawing%d.xml" dn)))
    end;
    (* A header's note as its comment, which Excel draws through VML. *)
    if !comments <> [] then begin
      incr comments_n;
      let n = !comments_n in
      let cs = List.rev !comments in
      let x = Buffer.create 1024 in
      Buffer.add_string x decl;
      Buffer.add_string x
        (Printf.sprintf
           {|<comments xmlns="%s"><authors><author>lfm</author></authors><commentList>|} ns_main);
      List.iter
        (fun (c, r, note) ->
          Buffer.add_string x
            (Printf.sprintf {|<comment ref="%s" authorId="0"><text>%s</text></comment>|}
               (Ast.cell_name c r) (t_element note)))
        cs;
      Buffer.add_string x "</commentList></comments>";
      part (Printf.sprintf "xl/comments%d.xml" n) (Buffer.contents x);
      override (Printf.sprintf "/xl/comments%d.xml" n) (ct "spreadsheetml.comments+xml");
      let v = Buffer.create 1024 in
      Buffer.add_string v
        (Printf.sprintf
           {|<xml xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office" xmlns:x="urn:schemas-microsoft-com:office:excel"><o:shapelayout v:ext="edit"><o:idmap v:ext="edit" data="%d"/></o:shapelayout><v:shapetype id="_x0000_t202" coordsize="21600,21600" o:spt="202" path="m,l,21600r21600,l21600,xe"><v:stroke joinstyle="miter"/><v:path gradientshapeok="t" o:connecttype="rect"/></v:shapetype>|}
           n);
      List.iteri
        (fun k (c, r, _) ->
          Buffer.add_string v
            (Printf.sprintf
               {|<v:shape id="_x0000_s%d" type="#_x0000_t202" style="position:absolute;margin-left:80pt;margin-top:2pt;width:160pt;height:60pt;z-index:%d;visibility:hidden" fillcolor="#ffffe1" o:insetmode="auto"><v:fill color2="#ffffe1"/><v:shadow on="t" color="black" obscured="t"/><v:path o:connecttype="none"/><v:textbox style="mso-direction-alt:auto"><div style="text-align:left"></div></v:textbox><x:ClientData ObjectType="Note"><x:MoveWithCells/><x:SizeWithCells/><x:Anchor>%d, 15, %d, 2, %d, 15, %d, 16</x:Anchor><x:AutoFill>False</x:AutoFill><x:Row>%d</x:Row><x:Column>%d</x:Column></x:ClientData></v:shape>|}
               ((n * 1024) + k + 1)
               (k + 1) c (r - 1) (c + 2) (r + 3) (r - 1) (c - 1)))
        cs;
      Buffer.add_string v "</xml>";
      part (Printf.sprintf "xl/drawings/vmlDrawing%d.vml" n) (Buffer.contents v);
      let vml = rel "vmlDrawing" (Printf.sprintf "../drawings/vmlDrawing%d.vml" n) in
      ignore (rel "comments" (Printf.sprintf "../comments%d.xml" n));
      add (Printf.sprintf {|<legacyDrawing r:id="%s"/>|} vml)
    end;
    add "</worksheet>";
    let name = Printf.sprintf "xl/worksheets/sheet%d.xml" (index + 1) in
    part name (Buffer.contents b);
    override ("/" ^ name) (ct "spreadsheetml.worksheet+xml");
    if !sheet_rels <> [] then
      part
        (Printf.sprintf "xl/worksheets/_rels/sheet%d.xml.rels" (index + 1))
        (rels (List.rev !sheet_rels))
  in
  List.iteri sheet_xml sheets;
  (* The list sheet, when a dropdown needs it. *)
  let lists = List.rev !lists in
  let all_sheets =
    List.map (fun (l : L.sheet) -> (l.name, l.hidden)) sheets
    @ if lists = [] then [] else [ (lists_name, true) ]
  in
  if lists <> [] then begin
    let b = Buffer.create 1024 in
    let longest = List.fold_left (fun m l -> max m (List.length l)) 0 lists in
    Buffer.add_string b decl;
    Buffer.add_string b
      (Printf.sprintf {|<worksheet xmlns="%s"><dimension ref="A1:%s"/><sheetData>|} ns_main
         (Ast.cell_name (List.length lists) longest));
    for r = 1 to longest do
      Buffer.add_string b (Printf.sprintf {|<row r="%d">|} r);
      List.iteri
        (fun k values ->
          match List.nth_opt values (r - 1) with
          | Some v ->
              Buffer.add_string b
                (Printf.sprintf {|<c r="%s" t="s"><v>%d</v></c>|}
                   (Ast.cell_name (k + 1) r)
                   (string_id strings v))
          | None -> ())
        lists;
      Buffer.add_string b "</row>"
    done;
    Buffer.add_string b "</sheetData></worksheet>";
    let name = Printf.sprintf "xl/worksheets/sheet%d.xml" (List.length sheets + 1) in
    part name (Buffer.contents b);
    override ("/" ^ name) (ct "spreadsheetml.worksheet+xml")
  end;
  (* Defined names: named cells, so formulas read as words; each table's header row on every
     printed page and only the rows it holds data in (styled empty rows would print as blank
     pages). *)
  let defined =
    List.concat
      [
        List.concat
          (List.mapi
             (fun i (l : L.sheet) ->
               match l.table with
               | None -> []
               | Some t ->
                   let s = quoted l.name in
                   [
                     ( "_xlnm.Print_Area",
                       Some i,
                       Printf.sprintf "OFFSET(%s!$A$1,0,0,MAX(1,COUNTA(%s!$A$1:$A$%d)),%d)" s s
                         t.last (List.length t.columns) );
                     ("_xlnm.Print_Titles", Some i, s ^ "!$1:$1");
                   ])
             sheets);
        Hashtbl.fold
          (fun name (t : L.target) acc ->
            if t.area = None && Parse.definable name then
              let c, r = t.pos in
              (name, None, Printf.sprintf "%s!$%s$%d" (quoted t.tsheet) (Ast.column_name c) r)
              :: acc
            else acc)
          ed.names [];
      ]
    |> List.sort compare
  in
  let wb = Buffer.create 2048 in
  let add = Buffer.add_string wb in
  add decl;
  add (Printf.sprintf {|<workbook xmlns="%s" xmlns:r="%s">|} ns_main ns_r);
  (* CT_Workbook: fileVersion, fileSharing, workbookPr, workbookProtection, bookViews, sheets, …,
     definedNames, calcPr. *)
  add {|<workbookPr/><bookViews><workbookView activeTab="0"/></bookViews><sheets>|};
  List.iteri
    (fun i (name, hidden) ->
      add
        (Printf.sprintf {|<sheet name="%s" sheetId="%d"%s r:id="rId%d"/>|} (esc name) (i + 1)
           (if hidden && i > 0 then {| state="hidden"|} else "")
           (i + 1)))
    all_sheets;
  add "</sheets>";
  if defined <> [] then begin
    add "<definedNames>";
    List.iter
      (fun (name, local, refers) ->
        add
          (Printf.sprintf "<definedName name=\"%s\"%s>%s</definedName>" name
             (match local with Some i -> Printf.sprintf {| localSheetId="%d"|} i | None -> "")
             (esc refers)))
      defined;
    add "</definedNames>"
  end;
  (* Apps recompute on open; the cached values serve previews that do not calculate. *)
  add {|<calcPr calcId="191029" fullCalcOnLoad="1"/></workbook>|};
  let n = List.length all_sheets in
  part "xl/workbook.xml" (Buffer.contents wb);
  part "xl/_rels/workbook.xml.rels"
    (rels
       (List.mapi
          (fun i _ ->
            ( Printf.sprintf "rId%d" (i + 1),
              rel_type "worksheet",
              Printf.sprintf "worksheets/sheet%d.xml" (i + 1) ))
          all_sheets
       @ [
           (Printf.sprintf "rId%d" (n + 1), rel_type "styles", "styles.xml");
           (Printf.sprintf "rId%d" (n + 2), rel_type "theme", "theme/theme1.xml");
           (Printf.sprintf "rId%d" (n + 3), rel_type "sharedStrings", "sharedStrings.xml");
         ]));
  part "xl/styles.xml" st.xml;
  part "xl/theme/theme1.xml" theme;
  part "xl/sharedStrings.xml" (sst_xml strings);
  part "docProps/core.xml"
    (decl
    ^ Printf.sprintf
        {|<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><dc:creator>lfm</dc:creator><cp:lastModifiedBy>lfm</cp:lastModifiedBy><dc:language>%s</dc:language><dcterms:created xsi:type="dcterms:W3CDTF">%s</dcterms:created><dcterms:modified xsi:type="dcterms:W3CDTF">%s</dcterms:modified></cp:coreProperties>|}
        (esc ed.edition.language) created created);
  part "docProps/app.xml"
    (decl
   ^ {|<Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties"><Application>lfm</Application><DocSecurity>0</DocSecurity></Properties>|}
    );
  part "_rels/.rels"
    (rels
       [
         ("rId1", rel_type "officeDocument", "xl/workbook.xml");
         ( "rId2",
           "http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties",
           "docProps/core.xml" );
         ("rId3", rel_type "extended-properties", "docProps/app.xml");
       ]);
  override "/xl/workbook.xml" (ct "spreadsheetml.sheet.main+xml");
  override "/xl/styles.xml" (ct "spreadsheetml.styles+xml");
  override "/xl/theme/theme1.xml" (ct "theme+xml");
  override "/xl/sharedStrings.xml" (ct "spreadsheetml.sharedStrings+xml");
  override "/docProps/core.xml" "application/vnd.openxmlformats-package.core-properties+xml";
  override "/docProps/app.xml" (ct "extended-properties+xml");
  let types = Buffer.create 2048 in
  Buffer.add_string types decl;
  Buffer.add_string types
    {|<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>|};
  if !comments_n > 0 then
    Buffer.add_string types
      (Printf.sprintf {|<Default Extension="vml" ContentType="%s"/>|} (ct "vmlDrawing"));
  Buffer.add_string types {|<Default Extension="xml" ContentType="application/xml"/>|};
  List.iter
    (fun (name, typ) ->
      Buffer.add_string types
        (Printf.sprintf {|<Override PartName="%s" ContentType="%s"/>|} name typ))
    (List.sort compare !overrides);
  Buffer.add_string types "</Types>";
  let parts =
    ("[Content_Types].xml", Buffer.contents types)
    :: List.sort (fun (a, _) (b, _) -> compare a b) !parts
  in
  { parts; formulas = List.rev !formulas }

let zip t = Lfm_native.Deflate.ordered t.parts

(* ── Tests ── *)

(* A form with an input of every type and a table with input columns of every kind, in German. *)
let%fixture inputs_workbook =
  {|{"editions":[{"key":"de","language":"de","currency":"EUR"}],"sheets":[
{"key":"s","name":"Setup","kind":"form","cells":[
 {"name":"rate","label":"Rate","type":"percent","value":0.2,"note":"Your tax rate."},
 {"name":"start","label":"Start","type":"date"},
 {"name":"fee","label":"Fee","type":"money","value":5},
 {"name":"count","label":"Count","type":"number","value":3},
 {"name":"who","label":"Who","type":"text"},
 {"name":"kind","label":"Kind","type":"enum","values":["a","b"]}]},
{"key":"log","name":"Log","kind":"table","rows":20,"columns":[
 {"key":"day","title":"Day","type":"date"},
 {"key":"what","title":"What","type":"text"},
 {"key":"cat","title":"Cat","type":"enum","values":["x","y"]},
 {"key":"amount","title":"Amount","type":"money"},
 {"key":"net","title":"Net","type":"money","formula":"=[.amount]*(1-[rate])"}]},
{"key":"r","name":"Report","kind":"report","cells":[{"at":"B2","formula":"=SUM([log.net])+[fee]*[count]"}]}]}|}

let%fixture written_inputs () =
  match Workbook.read inputs_workbook with
  | Ok (w, _) ->
      let ed, problems = L.make ~now:46000 w (List.hd w.editions) in
      assert (problems = []);
      write ~created:"2026-10-19T00:00:00Z" (palette "") (fst (Fill.fill ed w Workbook.empty))
  | Error _ -> failwith "fixture"

(* Each validation of a sheet as (type, errorStyle, error, sqref). *)
let%fixture validations_of (t : t) sheet =
  match Xml.read (List.assoc sheet t.parts) with
  | Ok ws ->
      List.concat_map
        (fun dvs ->
          List.map
            (fun dv ->
              let a k = Option.value ~default:"" (Xml.attr dv k) in
              (a "type", a "errorStyle", a "error", a "sqref"))
            (Xml.find_all dvs "dataValidation"))
        (Option.to_list (Xml.find ws "dataValidations"))
  | Error _ -> []

let%test
    "number, money, percent and date inputs refuse text with a stop in the edition's language; \
     dropdowns still warn; inputs taking the same share one validation" =
  let t = written_inputs () in
  let number = "Bitte eine Zahl eingeben." and date = "Bitte ein Datum eingeben." in
  validations_of t "xl/worksheets/sheet1.xml"
  = [
      ("decimal", "stop", number, "C3");
      ("date", "stop", date, "C4");
      ("decimal", "stop", number, "C5 C6");
      ("list", "warning", "", "C8");
    ]
  && validations_of t "xl/worksheets/sheet2.xml"
     = [
         ("date", "stop", date, "A2:A21");
         ("list", "warning", "", "C2:C21");
         ("decimal", "stop", number, "D2:D21");
       ]
  && validations_of t "xl/worksheets/sheet3.xml" = []
