(* Ported from Go lfm's internal/theme and the metrics of internal/document/theme.go. *)

module Concept = Lfm_concept.Concept
module Color = Lfm_palette.Color
module Utf8 = Lfm_base.Utf8

type t = {
  text : string;
  heading : string;
  base : float;
  leading : float;
  ratio : float;
  indent : bool;
  heading_bold : bool;
  heading_accent : bool;
  table : string;
  ornament : string;
  ink : string;
  muted : string;
  accent : string;
  tint : string;
  stroke : string;
}

let pair hex i = match int_of_string_opt ("0x" ^ String.sub hex i 2) with Some v -> v | None -> 0

let mix hex malformed f =
  let hex = Option.value (Lfm_base.Text.drop_prefix ~prefix:"#" hex) ~default:hex in
  if String.length hex <> 6 then malformed
  else
    "#"
    ^ String.concat ""
        (List.map
           (fun i ->
             Printf.sprintf "%02X" (Float.to_int (Float.round (f (float_of_int (pair hex i))))))
           [ 0; 2; 4 ])

let tint hex share = mix hex "#FFFFFF" (fun v -> Float.fma (255. -. v) share v)
let shade hex share = mix hex "#000000" (fun v -> v *. (1. -. share))

let base =
  {
    text = "";
    heading = "";
    base = 10.5;
    leading = 1.42;
    ratio = 1.25;
    indent = false;
    heading_bold = true;
    heading_accent = false;
    table = "booktabs";
    ornament = "·";
    ink = "#1E1F22";
    muted = "#5B5F66";
    accent = "#1E1F22";
    tint = tint "#1E1F22" 0.92;
    stroke = "#C9CCD1";
  }

let families t =
  if t.text = "" then []
  else if t.heading = "" || t.heading = t.text then [ t.text ]
  else [ t.text; t.heading ]

let contrast a b =
  match (Color.hex a, Color.hex b) with Some a, Some b -> Some (Color.contrast a b) | _ -> None

let unreadable what c = Printf.sprintf "%s %s is not a colour; write it as #RRGGBB." what c

let hex c =
  String.uppercase_ascii (Option.value (Lfm_base.Text.drop_prefix ~prefix:"#" c) ~default:c)

let half pt = Float.round (pt *. 2.) /. 2.

let color_problems m =
  let unread =
    List.filter_map
      (fun (what, c) -> if Color.hex c = None then Some (unreadable what c) else None)
      [
        ("The ink", m.ink);
        ("The muted color", m.muted);
        ("The accent", m.accent);
        ("The tint", m.tint);
      ]
  in
  let check c ground need msg =
    match contrast c ground with Some r when r < need -> Some (msg r) | _ -> None
  in
  unread
  @ List.filter_map Fun.id
      [
        check m.ink "#FFFFFF" 7. (fun c ->
            Printf.sprintf "The ink %s has a contrast of %.1f:1 on white; body text needs 7:1."
              m.ink c);
        check m.muted "#FFFFFF" 4.5 (fun c ->
            Printf.sprintf
              "The muted color %s has a contrast of %.1f:1 on white; small text needs 4.5:1."
              m.muted c);
        check m.accent "#FFFFFF" 4.5 (fun c ->
            Printf.sprintf
              "The accent %s has a contrast of %.1f:1 on white; headings and links in it need \
               4.5:1. Darken it."
              m.accent c);
        check m.ink m.tint 7. (fun c ->
            Printf.sprintf
              "Text on the tint %s has a contrast of %.1f:1; boxes and table headers need 7:1. \
               Lighten the tint."
              m.tint c);
      ]

let design_hint = "Change the accent, the fonts or the typesetting in the concept's Look."

(* ── Look ── *)

type look = {
  text_font : string;
  head_font : string;
  accent_color : string;
  paragraphs : string;
  tables : string;
  headings : string;
  heading_color : string;
  text_size : float;
  line_height : float;
  heading_scale : float;
  glyph : string;
}

let empty_look =
  {
    text_font = "";
    head_font = "";
    accent_color = "";
    paragraphs = "";
    tables = "";
    headings = "";
    heading_color = "";
    text_size = 0.;
    line_height = 0.;
    heading_scale = 0.;
    glyph = "";
  }

type problem = { line : int; message : string; hint : string }

let choices =
  [
    ("Paragraphs", [ "spaced"; "indented" ], fun l v -> { l with paragraphs = v });
    ("Tables", [ "booktabs"; "hairline"; "grid" ], fun l v -> { l with tables = v });
    ("Headings", [ "bold"; "regular" ], fun l v -> { l with headings = v });
    ("Heading color", [ "ink"; "accent" ], fun l v -> { l with heading_color = v });
  ]

let sizes =
  [
    ("Text size", "pt", 8., 14., fun l v -> { l with text_size = v });
    ("Line height", "times the text size", 1.15, 1.9, fun l v -> { l with line_height = v });
    ("Heading scale", "times the size below", 1.05, 1.6, fun l v -> { l with heading_scale = v });
  ]

(* A decimal number as Go's ParseFloat reads one in a Look: sign, digits, a point, an exponent.
   Go also took hex floats, "Inf" and "NaN" (which slipped through its range check). *)
let decimal s =
  let n = String.length s in
  let i = ref 0 and digits = ref 0 in
  let skip_digits () =
    while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do
      incr i;
      incr digits
    done
  in
  if !i < n && (s.[!i] = '+' || s.[!i] = '-') then incr i;
  skip_digits ();
  if !i < n && s.[!i] = '.' then (
    incr i;
    skip_digits ());
  let mantissa = !digits > 0 in
  if mantissa && !i < n && (s.[!i] = 'e' || s.[!i] = 'E') then begin
    incr i;
    if !i < n && (s.[!i] = '+' || s.[!i] = '-') then incr i;
    digits := 0;
    skip_digits ();
    if !digits = 0 then i := -1
  end;
  if mantissa && !i = n then float_of_string_opt s else None

(* Go's unicode.IsControl: C0, DEL and C1. *)
let family_name v =
  let n = String.length v in
  let rec ok i =
    i >= n
    ||
    let cp, len = Utf8.decode v i in
    (not (cp = 0xFFFD && len = 1)) && (not (cp < 0x20 || (cp >= 0x7F && cp <= 0x9F))) && ok (i + len)
  in
  ok 0

let hex6 v =
  String.length v = 7
  && v.[0] = '#'
  && String.for_all
       (function '0' .. '9' | 'a' .. 'f' | 'A' .. 'F' -> true | _ -> false)
       (String.sub v 1 6)

let parse_look = function
  | None -> (empty_look, [])
  | Some (s : Concept.section) ->
      let found = ref [] in
      let add line message hint = found := { line; message; hint } :: !found in
      let field label = Concept.field s label in
      let q = Lfm_base.Text.quote in
      if Option.is_some (field "Theme") then
        add
          (snd (Option.get (field "Theme")))
          "Look's \"Theme:\" is gone: a concept decides its faces and typesetting itself."
          "Name the families in Text font: and Heading font:, the accent in Accent:, and where the \
           base does not fit the product, Paragraphs:, Tables:, Headings:, Heading color:, Text \
           size:, Line height:, Heading scale: or Ornament:.";
      let font label =
        let v = Option.fold ~none:"" ~some:fst (field label) in
        if family_name v then v
        else begin
          add s.line
            (Printf.sprintf "Look's \"%s:\" %s is not a font family name." label (q v))
            "Name the family exactly as its font files call themselves.";
          ""
        end
      in
      let text_font = font "Text font" in
      let head_font = font "Heading font" in
      if String.trim (Option.fold ~none:"" ~some:fst (field "Text font")) = "" then
        add s.line "Look names no \"Text font:\"."
          "Name the family the concept chose for running text, exactly as its font files call \
           themselves; Heading font: names a second family when headings use one.";
      let l = { empty_look with text_font; head_font } in
      let l =
        match field "Accent" with
        | None -> l
        | Some (v, _) when hex6 v -> { l with accent_color = v }
        | Some (v, line) ->
            add line
              (Printf.sprintf "Look's \"Accent:\" %s is not a #rrggbb color." (q v))
              "Give the accent the concept chose as #rrggbb, or leave it out for a set in its ink.";
            l
      in
      let l =
        List.fold_left
          (fun l (label, values, set) ->
            match field label with
            | None -> l
            | Some (v, line) ->
                let v = Utf8.lowercase (Utf8.trim v) in
                if List.mem v values then set l v
                else begin
                  add line
                    (Printf.sprintf "Look's \"%s:\" %s is not one of %s." label (q v)
                       (String.concat ", " values))
                    ("Leave it out for " ^ List.hd values ^ ", or name one of the others.");
                  l
                end)
          l choices
      in
      let l =
        List.fold_left
          (fun l (label, unit, low, high, set) ->
            match field label with
            | None -> l
            | Some (v, line) -> (
                let t = Utf8.trim v in
                let t =
                  if String.ends_with ~suffix:"pt" t then String.sub t 0 (String.length t - 2)
                  else t
                in
                match decimal (Utf8.trim t) with
                | Some n when n >= low && n <= high -> set l n
                | _ ->
                    add line
                      (Printf.sprintf "Look's \"%s:\" %s is not between %g and %g %s." label (q v)
                         low high unit)
                      "Give a number in that range, or leave it out for the base.";
                    l))
          l sizes
      in
      let l =
        match field "Ornament" with
        | None -> l
        | Some (v, line) ->
            let g = Utf8.trim v in
            if g = "" || Utf8.length g > 2 || String.contains g ' ' || String.contains g '\t' then begin
              add line
                (Printf.sprintf "Look's \"Ornament:\" %s is not one glyph." (q v))
                "Give the one character a section break shows, or leave it out for the base.";
              l
            end
            else { l with glyph = g }
      in
      (l, List.rev !found)

let resolve l =
  let t =
    {
      base with
      text = l.text_font;
      heading = (if l.head_font = "" then l.text_font else l.head_font);
    }
  in
  let t =
    if l.accent_color = "" then t
    else { t with accent = l.accent_color; tint = tint l.accent_color 0.9 }
  in
  {
    t with
    indent = l.paragraphs = "indented";
    table = (if l.tables = "" then t.table else l.tables);
    heading_bold = l.headings <> "regular";
    heading_accent = l.heading_color = "accent";
    base = (if l.text_size > 0. then l.text_size else t.base);
    leading = (if l.line_height > 0. then l.line_height else t.leading);
    ratio = (if l.heading_scale > 0. then l.heading_scale else t.ratio);
    ornament = (if l.glyph = "" then t.ornament else l.glyph);
  }

(* ── On a paper ── *)

type metrics = {
  theme : t;
  paper : Paper.t;
  small : float;
  h3 : float;
  h2 : float;
  h1 : float;
  title : float;
  line : float;
  head_line : float;
  unit : float;
  margin : float;
  top : float;
  bottom : float;
  header : float;
  text_width : float;
  measure : float;
  print_line : float;
  print_head_factor : float;
}

let layout t (paper : Paper.t) ~(text : Sfnt.face option) ~(heading : Sfnt.face option) =
  let h1 = half (t.base *. t.ratio *. t.ratio) in
  let title = half (t.base *. (t.ratio ** 4.)) in
  let title = if title < h1 +. 6. then half (h1 *. 1.6) else title in
  let line = Float.round (t.base *. t.leading *. 2.) /. 2. in
  (* Side margins follow from a comfortable measure of about 72 characters, between 19 mm (home
     printers) and 40 mm, so small text on wide paper still reads in lines a reader can follow. *)
  let avg = match text with Some f when f.avg_char > 0. -> f.avg_char | _ -> 0.5 in
  let char_mm = avg *. t.base *. 25.4 /. 72. in
  let margin = Float.min 40. (Float.max 19. (Float.fma (-72.) char_mm paper.width_mm /. 2.)) in
  let margin = Float.round (margin *. 2.) /. 2. in
  let text_width = Float.fma (-2.) margin paper.width_mm in
  let natural = function Some (f : Sfnt.face) when f.natural > 0. -> f.natural | _ -> 1.2 in
  {
    theme = t;
    paper;
    small = Float.max 8. (half (t.base /. t.ratio));
    h3 = half (t.base *. Float.sqrt t.ratio);
    h2 = half (t.base *. t.ratio);
    h1;
    title;
    line;
    head_line = 1.15;
    unit = line /. 4.;
    margin;
    top = 22.;
    bottom = 24.;
    header = 11.;
    text_width;
    measure = text_width /. char_mm;
    (* Word for Windows sets a single line at the win metrics, the tallest of the apps: a document
       that fits the print fits Word, Pages and LibreOffice. *)
    print_line = Float.max line (t.base *. natural text);
    print_head_factor = Float.max 1.15 (natural heading);
  }

let measure_problems m =
  if m.measure < 45. || m.measure > 90. then
    [
      Printf.sprintf "Body lines hold about %.0f characters on %s; readable text keeps 45 to 90."
        m.measure m.paper.key;
    ]
  else []

(* ── DrawingML ── *)

let escape s =
  let b = Buffer.create (String.length s) in
  String.iter
    (function
      | '<' -> Buffer.add_string b "&lt;"
      | '>' -> Buffer.add_string b "&gt;"
      | '&' -> Buffer.add_string b "&amp;"
      | '\'' -> Buffer.add_string b "&#39;"
      | '"' -> Buffer.add_string b "&#34;"
      | c -> Buffer.add_char b c)
    s;
  Buffer.contents b

let drawingml m =
  (* Word and PowerPoint offer six accents; all come from the set's own colours. *)
  let accents =
    [ m.accent; tint m.accent 0.35; m.muted; shade m.accent 0.35; tint m.muted 0.4; m.ink ]
  in
  let acc =
    String.concat ""
      (List.mapi
         (fun i a ->
           Printf.sprintf {|<a:accent%d><a:srgbClr val="%s"/></a:accent%d>|} (i + 1) (hex a) (i + 1))
         accents)
  in
  let ln w =
    Printf.sprintf
      {|<a:ln w="%d" cap="flat" cmpd="sng" algn="ctr"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:prstDash val="solid"/><a:miter lim="800000"/></a:ln>|}
      w
  in
  let solid = {|<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>|} in
  let effect_style = {|<a:effectStyle><a:effectLst/></a:effectStyle>|} in
  String.concat ""
    [
      {|<a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="lfm"><a:themeElements>|};
      Printf.sprintf
        {|<a:clrScheme name="lfm"><a:dk1><a:srgbClr val="%s"/></a:dk1><a:lt1><a:srgbClr val="FFFFFF"/></a:lt1><a:dk2><a:srgbClr val="%s"/></a:dk2><a:lt2><a:srgbClr val="%s"/></a:lt2>%s<a:hlink><a:srgbClr val="%s"/></a:hlink><a:folHlink><a:srgbClr val="%s"/></a:folHlink></a:clrScheme>|}
        (hex m.ink) (hex m.muted) (hex m.tint) acc (hex m.accent) (hex m.muted);
      Printf.sprintf
        {|<a:fontScheme name="lfm"><a:majorFont><a:latin typeface="%s"/><a:ea typeface=""/><a:cs typeface=""/></a:majorFont><a:minorFont><a:latin typeface="%s"/><a:ea typeface=""/><a:cs typeface=""/></a:minorFont></a:fontScheme>|}
        (escape m.heading) (escape m.text);
      {|<a:fmtScheme name="lfm"><a:fillStyleLst>|};
      solid;
      solid;
      solid;
      {|</a:fillStyleLst><a:lnStyleLst>|};
      ln 6350;
      ln 12700;
      ln 19050;
      {|</a:lnStyleLst><a:effectStyleLst>|};
      effect_style;
      effect_style;
      effect_style;
      {|</a:effectStyleLst><a:bgFillStyleLst>|};
      solid;
      solid;
      solid;
      {|</a:bgFillStyleLst></a:fmtScheme></a:themeElements><a:objectDefaults/><a:extraClrSchemeLst/></a:theme>|};
    ]

(* ── Tests ── *)

(* Looks that between them use every typesetting mechanism a concept decides. *)
let%fixture variants =
  [
    ("base", "Text font: Lora");
    ( "indented",
      "Text font: Lora\n\
       Paragraphs: indented\n\
       Headings: regular\n\
       Text size: 11.5\n\
       Line height: 1.35\n\
       Ornament: ❧\n\
       Accent: #7A2E2E" );
    ( "hairline",
      "Text font: Lora\n\
       Tables: hairline\n\
       Text size: 10\n\
       Line height: 1.45\n\
       Heading scale: 1.2\n\
       Accent: #1F4FD1" );
    ( "monochrome",
      "Text font: Lora\nTables: hairline\nText size: 10\nLine height: 1.5\nHeading scale: 1.125" );
    ( "accent-headings",
      "Text font: Lora\n\
       Headings: regular\n\
       Heading color: accent\n\
       Text size: 11\n\
       Line height: 1.45\n\
       Ornament: ❦\n\
       Accent: #9C4A2C" );
    ( "grid",
      "Text font: Lora\n\
       Tables: grid\n\
       Text size: 10\n\
       Line height: 1.4\n\
       Heading scale: 1.2\n\
       Ornament: ■\n\
       Accent: #2F4A6D" );
  ]

(* A Look section whose heading is line 3 and whose lines start at 5, as in a concept. *)
let%fixture section body =
  Some
    {
      Concept.name = "Look";
      file = "concept.md";
      line = 3;
      lines = List.mapi (fun i text -> { Concept.n = 5 + i; text }) (String.split_on_char '\n' body);
    }

let%fixture look body = parse_look (section body)
let%fixture messages body = List.map (fun (p : problem) -> p.message) (snd (look body))

let%fixture lora () =
  match Lfm_base.Fs.read "../book/data/fonts/Lora-Regular.bin" with
  | Some b -> Result.to_option (Sfnt.read b)
  | None -> None

let%test "every variant reads on white, tint and both papers with Lora, using all three tables" =
  let text = lora () in
  text <> None
  && List.for_all
       (fun (_, body) ->
         let l, found = look body in
         let m = resolve l in
         found = []
         && color_problems m = []
         && m.text = "Lora" && m.heading = "Lora" && m.leading > 1. && m.ratio > 1.
         && m.ornament <> ""
         && List.for_all (fun p -> measure_problems (layout m p ~text ~heading:text) = []) Paper.all)
       variants
  && List.sort_uniq compare (List.map (fun (_, b) -> (resolve (fst (look b))).table) variants)
     = [ "booktabs"; "grid"; "hairline" ]

let%test "the base holds no faces and its accent is the ink" =
  base.text = "" && base.heading = "" && base.accent = base.ink && families base = []

let%test "the base laid out: Go's sizes, and the print's line follows Lora's win metrics" =
  let m = layout { base with text = "Lora" } Paper.a4 ~text:(lora ()) ~heading:(lora ()) in
  (m.small, m.h3, m.h2, m.h1, m.title, m.line, m.unit) = (8.5, 11.5, 13., 16.5, 25.5, 15., 3.75)
  && m.print_line = 15.75 && m.print_head_factor = 1.5 && m.margin = 40.
  && (layout base Paper.a4 ~text:None ~heading:None).print_line = 15.

let%test "a measure outside 45 to 90 is reported" =
  let m = layout { base with base = 6. } Paper.letter ~text:None ~heading:None in
  measure_problems m
  = [ "Body lines hold about 128 characters on letter; readable text keeps 45 to 90." ]

let%test "contrast: known values, and a malformed colour is none" =
  let near a b = match a with Some a -> Float.abs (a -. b) < 0.01 | None -> false in
  near (contrast "#000000" "#FFFFFF") 21.
  && near (contrast "#FFFFFF" "#000000") 21.
  && near (contrast "#777777" "#777777") 1.
  && near (contrast "777777" "#ffffff") 4.478
  && near (contrast "#FF0000" "#FFFFFF") 3.998
  && contrast "#GGGGGG" "#FFFFFF" = None

let%test "tint endpoints, hex and half" =
  tint "#1f4fd1" 0. = "#1F4FD1"
  && tint "#1F4FD1" 1. = "#FFFFFF"
  && tint "#000000" 0.5 = "#808080"
  && tint "336699" 0.9 = "#EBF0F5"
  && tint "#abc" 0.5 = "#FFFFFF"
  && shade "#abc" 0.5 = "#000000"
  && shade "#808080" 1. = "#000000"
  && hex "#1f4fd1" = "1F4FD1"
  && hex "ABCDEF" = "ABCDEF"
  && List.for_all
       (fun (i, w) -> half i = w)
       [ (10., 10.); (10.2, 10.); (10.25, 10.5); (10.74, 10.5); (10.76, 11.); (13.333, 13.5) ]

let%test "colour problems name each weak colour" =
  let p =
    color_problems
      { base with ink = "#999999"; muted = "#BBBBBB"; accent = "#FFCC00"; tint = "#999999" }
  in
  List.length p = 4
  && color_problems { base with accent = "#12345" }
     = [ "The accent #12345 is not a colour; write it as #RRGGBB." ]
  && List.for_all2 Lfm_base.Text.contains p
       [ "ink #999999"; "muted color #BBBBBB"; "accent #FFCC00"; "tint #999999" ]

let%test "the Look reads every decision" =
  let l, found =
    look
      "- Text font: Merriweather\n\
       - Heading font: Montserrat\n\
       - Accent: #1F4FD1\n\
       Paragraphs: Indented\n\
       Tables: grid\n\
       Headings: regular\n\
       Heading color: accent\n\
       Text size: 11pt\n\
       Line height: 1.5\n\
       Heading scale: 1.2\n\
       Ornament: ❦"
  in
  let t = resolve l in
  found = []
  && l
     = {
         text_font = "Merriweather";
         head_font = "Montserrat";
         accent_color = "#1F4FD1";
         paragraphs = "indented";
         tables = "grid";
         headings = "regular";
         heading_color = "accent";
         text_size = 11.;
         line_height = 1.5;
         heading_scale = 1.2;
         glyph = "❦";
       }
  && t.indent && (not t.heading_bold) && t.heading_accent && t.base = 11.
  && t.tint = tint "#1F4FD1" 0.9
  && families t = [ "Merriweather"; "Montserrat" ]

let%test "the Look needs a text font, at the section's line" =
  List.for_all
    (fun body ->
      match snd (look body) with
      | [ { line = 3; message = "Look names no \"Text font:\"."; _ } ] -> true
      | _ -> false)
    [ "- Accent: #123456"; "- Text font: \n- Accent: #123456" ]
  &&
  let l, found = look "- Text font: Lora" in
  found = [] && (resolve l).heading = "Lora" && (resolve l).accent = base.ink

let%test "the obsolete Theme: line is reported at its line" =
  match snd (look "- Theme: warm\n- Text font: Lora") with
  | [ { line = 5; message; _ } ] -> Lfm_base.Text.contains message "\"Theme:\" is gone"
  | _ -> false

let%test "the Look rejects what is not a decision" =
  List.for_all
    (fun (line, want) ->
      let body =
        if String.starts_with ~prefix:"Text font:" line then "- " ^ line
        else "- Text font: Lora\n- " ^ line
      in
      match messages body with [ m ] -> Lfm_base.Text.contains m want | _ -> false)
    [
      ("Accent: blue", "not a #rrggbb color");
      ("Accent: #12345", "not a #rrggbb color");
      ("Paragraphs: wavy", "not one of spaced, indented");
      ("Tables: zebra", "not one of booktabs, hairline, grid");
      ("Headings: italic", "not one of bold, regular");
      ("Heading color: blue", "not one of ink, accent");
      ("Text size: 30", "not between 8 and 14");
      ("Line height: tall", "not between 1.15 and 1.9");
      ("Heading scale: 2", "not between 1.05 and 1.6");
      ("Heading scale: NaN", "not between 1.05 and 1.6");
      ("Ornament: * * *", "not one glyph");
      ("Text font: A\000B", "not a font family name");
    ]
  && messages "- Text font: Lora\n- Text size: 30"
     = [ {|Look's "Text size:" "30" is not between 8 and 14 pt.|} ]

let%test "no Look section: the empty look, nothing reported" = parse_look None = (empty_look, [])

let%test "DrawingML names the fonts escaped, the ink and six accents" =
  let x = drawingml { base with text = {|Fira & "Sans"|}; heading = "A<B" } in
  let count sub =
    let rec go from n =
      match Lfm_base.Text.find ~from x sub with Some i -> go (i + 1) (n + 1) | None -> n
    in
    go 0 0
  in
  Lfm_base.Text.contains x {|<a:majorFont><a:latin typeface="A&lt;B"/>|}
  && Lfm_base.Text.contains x {|<a:minorFont><a:latin typeface="Fira &amp; &#34;Sans&#34;"/>|}
  && Lfm_base.Text.contains x {|<a:dk1><a:srgbClr val="1E1F22"/></a:dk1>|}
  && count "<a:accent" = 6
  && Lfm_base.Text.contains x {|<a:accent1><a:srgbClr val="1E1F22"/>|}
  && List.for_all
       (fun (_, b) ->
         let t = resolve (fst (look b)) in
         Lfm_base.Text.contains (drawingml t)
           ({|<a:accent1><a:srgbClr val="|} ^ hex t.accent ^ {|"/>|}))
       variants

let%prop "any Look gives a look and findings on its own lines [budget 200ms: 500 Looks]" =
  let open Fennec_hunt_prop.Gen in
  let label =
    oneof_list
      [ "Text font: "; "Heading font: "; "Accent: "; "Paragraphs: "; "Tables: "; "Headings: ";
        "Heading color: "; "Text size: "; "Line height: "; "Heading scale: "; "Ornament: ";
        "Theme: "; "- "; "" ]
  in
  let value = oneof [ string; oneof_list [ "11pt"; "1.5"; "#1F4FD1"; "❦"; "grid"; "Lora"; "" ] ] in
  let line = map2 ( ^ ) label value in
  Fennec_hunt_prop.forall ~count:500 (list_size (int_range 0 8) line) (fun lines ->
      let body = String.concat "\n" lines in
      let l, found = look body in
      ignore (drawingml (resolve l));
      let last = 4 + List.length (String.split_on_char '\n' body) in
      List.for_all (fun (p : problem) -> p.line >= 3 && p.line <= last) found)
[@@ocamlformat "disable"]
