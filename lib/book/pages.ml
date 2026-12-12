let trims =
  [
    ("5x8in", (360., 576.));
    ("5.5x8.5in", (396., 612.));
    ("6x9in", (432., 648.));
    ("A5", (419.53, 595.28));
    ("A4", (595.28, 841.89));
    ("letter", (612., 792.));
  ]

let default_trim = "5x8in"

type part = { n : int; title : string; body : string }

type printed = {
  screen : string;
  paperback : string;
  pages : int;
  x1a : Lfm_native.Print.x1a option;
}

let esc = Markdown.escape

let font_face =
  let face (key, weight, style) =
    match List.assoc_opt key Fonts_data.files with
    | Some b64 ->
        Printf.sprintf
          "@font-face{font-family:\"Lora\";font-weight:%s;font-style:%s;src:url(data:font/ttf;base64,%s)}\n"
          weight style b64
    | None -> ""
  in
  lazy
    (String.concat ""
       (List.map face
          [
            ("Lora-Regular", "400", "normal");
            ("Lora-Italic", "400", "italic");
            ("Lora-Bold", "700", "normal");
            ("Lora-BoldItalic", "700", "italic");
          ]))

let css =
  "html{font-family:\"Lora\",serif;font-size:10.5pt;line-height:1.42;hyphens:auto}\n\
   body{margin:0}\n\
   section{margin:0}\n\
   h1{font-size:1.5em;font-weight:700;text-align:center;line-height:1.2;margin:2.4em 0 1.6em}\n\
   h1 .label{display:block;font-size:.62em;font-weight:400;letter-spacing:.08em;margin-bottom:.5em}\n\
   h2,h3{font-size:1.05em;margin:1.4em 0 .5em}\n\
   p{margin:0;text-indent:1.3em;text-align:justify}\n\
   h1+p,h2+p,h3+p,hr+p,figure+p,blockquote+p,ul+p,ol+p{text-indent:0}\n\
   hr.scene{border:0;height:1.4em;margin:0}\n\
   figure{margin:1em 0;text-align:center;break-inside:avoid}\n\
   figure img{max-width:100%;max-height:60vh}\n\
   blockquote{margin:.8em 1.4em;font-style:italic}\n\
   .footnotes{margin-top:1.6em;font-size:.86em}\n\
   .titlepage{text-align:center;padding-top:28%}\n\
   .titlepage h1{margin:0 0 .6em}.titlepage p{text-indent:0;text-align:center}\n\
   .imprint{padding-top:120%;font-size:.85em}.imprint p{text-indent:0;text-align:left;margin:.3em 0}\n\
   .matter p{text-indent:0;margin:0 0 .6em}\n\
   .contents ol{list-style:none;padding:0;margin:0}\n\
   .contents li{display:flex;margin:.25em 0}\n\
   .contents .t{flex:1}\n"

(* On paper a link is text: no colour, no underline. *)
let paper_css = "a{color:inherit;text-decoration:none}\n"

let document ~lang ~title ~subtitle ~author ~imprint ~front ~back ~extra ~numbers parts =
  let label, contents, _, _ = Epub.words lang in
  let page n = match List.assoc_opt n numbers with Some p -> string_of_int p | None -> "000" in
  Printf.sprintf
    "<!DOCTYPE html><html lang=\"%s\"><head><meta \
     charset=\"utf-8\"/><style>%s%s%s</style></head><body>\n\
     <section class=\"titlepage nonumber\"><h1>%s</h1>%s<p>%s</p></section>\n\
     %s<section class=\"contents nonumber\" id=\"contents\"><h1>%s</h1><ol>%s</ol></section>\n\
     %s\n\
     %s\n\
     <section class=\"imprint nonumber\">%s</section></body></html>"
    lang (Lazy.force font_face) css extra (esc title)
    (if subtitle = "" then "" else Printf.sprintf "<p>%s</p>" (esc subtitle))
    (esc author)
    (String.concat ""
       (List.map
          (fun (t, body) ->
            Printf.sprintf "<section class=\"matter nonumber\"><h1>%s</h1>\n%s</section>\n" (esc t)
              body)
          front))
    (esc contents)
    (String.concat ""
       (List.map
          (fun p ->
            Printf.sprintf "<li><span class=\"t\">%s %d: %s</span><span>%s</span></li>" (esc label)
              p.n (esc p.title)
              (page (Printf.sprintf "ch%02d" p.n)))
          parts
       @ List.mapi
           (fun i (t, _) ->
             Printf.sprintf "<li><span class=\"t\">%s</span><span>%s</span></li>" (esc t)
               (page (Printf.sprintf "back%d" i)))
           back))
    (String.concat "\n"
       (List.map
          (fun p ->
            Printf.sprintf
              "<section class=\"chapter\" id=\"ch%02d\"><h1><span class=\"label\">%s \
               %d</span>%s</h1>\n\
               %s</section>"
              p.n (esc label) p.n (esc p.title) p.body)
          parts))
    (String.concat "\n"
       (List.mapi
          (fun i (t, body) ->
            Printf.sprintf "<section class=\"matter\" id=\"back%d\"><h1>%s</h1>\n%s</section>" i
              (esc t) body)
          back))
    (String.concat "" (List.map (fun l -> Printf.sprintf "<p>%s</p>" (esc l)) imprint))

(* KDP's minimum inside margin by page count, in points. *)
let gutter pages =
  if pages <= 150 then 27.
  else if pages <= 300 then 36.
  else if pages <= 500 then 45.
  else if pages <= 700 then 54.
  else 63.

let print ~lang ~title ~subtitle ~author ?(imprint = []) ?(front = []) ?(back = []) ?x1a ~base ~trim
    ~css:extra parts =
  let size = Option.value (List.assoc_opt trim trims) ~default:(List.assoc default_trim trims) in
  let run ?x1a ~profile ~margins numbers =
    Lfm_native.Print.book ?x1a
      ~html:
        (document ~lang ~title ~subtitle ~author ~imprint ~front ~back
           ~extra:(if profile = `Paperback then paper_css ^ extra else extra)
           ~numbers parts)
      ~base ~lang ~title ~author ~size ~margins ~profile ~numbers:true ()
  in
  let ( let* ) = Result.bind in
  (* Twice each: the contents page's numbers come from the first pass, and its length does not
     change, so the second pass places every chapter where the first did. *)
  let screen_margins = { Lfm_native.Print.top = 45.; bottom = 50.; inner = 45.; outer = 45. } in
  let* s1 = run ~profile:`Screen ~margins:screen_margins [] in
  let* s2 = run ~profile:`Screen ~margins:screen_margins s1.starts in
  let paper g = { Lfm_native.Print.top = 45.; bottom = 50.; inner = g; outer = 36. } in
  let* p1 = run ~profile:`Paperback ~margins:(paper (gutter 0)) [] in
  (* IngramSpark's interior comes from the pass that may be the last: the same pages, replayed. *)
  let* p2 = run ?x1a ~profile:`Paperback ~margins:(paper (gutter p1.pages)) p1.starts in
  (* A wider gutter can add pages, and more pages can need a wider gutter: settle it once more. *)
  let* p3 =
    if gutter p2.pages = gutter p1.pages then Ok p2
    else run ?x1a ~profile:`Paperback ~margins:(paper (gutter p2.pages)) p2.starts
  in
  Ok { screen = s2.pdf; paperback = p3.pdf; pages = p3.pages; x1a = p3.x1a }

(* ── Tests ── *)

let%test
    "a book prints on screen and as a paperback: even pages, the same bytes twice [budget 500ms: \
     ten layouts of a 20-page book]" =
  let para =
    String.concat " " (List.init 60 (fun i -> Printf.sprintf "Satz %d mit einigen Worten mehr." i))
  in
  let parts =
    List.init 3 (fun i ->
        let m =
          Markdown.render ~lang:"de"
            (Printf.sprintf "# Kapitel %d\n\n%s\n\n%s\n\n%s" i para para para)
        in
        { n = i + 1; title = m.title; body = m.body })
  in
  let go () =
    print ~lang:"de" ~title:"Probe" ~subtitle:"" ~author:"A. Autorin" ~base:(Sys.getcwd ())
      ~trim:"5x8in" ~css:"" parts
  in
  match (go (), go ()) with
  | Ok a, Ok b ->
      a.pages mod 2 = 0
      && a.pages >= 6 && a.paperback = b.paperback && a.screen = b.screen
      && String.starts_with ~prefix:"%PDF" a.screen
  | Error e, _ | _, Error e ->
      print_endline e;
      false
