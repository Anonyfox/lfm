module T = Lfm_office.Theme

type doc = { key : string; title : string }

type input = {
  name : string;
  seller : string;
  version : string;
  docs : (string * string) list;
  theme : T.t;
  fonts : Lfm_office.Fonts.t;
}

type guide = { file : string; edition : Edition.t; html : string; pdf : string; pages : int }

let esc = Lfm_html.Html.escape_text
let slug name = Lfm_base.Slug.make ~max:60 ~fallback:"documents" name

let file_name title ext =
  let b = Buffer.create (String.length title) in
  String.iter
    (fun c ->
      if Char.code c >= 0x20 && not (String.contains {|/\:*?"<>||} c) then Buffer.add_char b c)
    title;
  let clean = String.trim (Buffer.contents b) in
  (if clean = "" then "Document" else clean) ^ "." ^ ext

let zip_name (e : Edition.t) = (Wording.for_lang e.lang).guide_title ^ ".pdf"
let print_name ~slug (e : Edition.t) = slug ^ "-" ^ e.key ^ "-start.pdf"

let copy_link raw =
  let prefix = "https://docs.google.com/document/d/" in
  match Lfm_base.Text.drop_prefix ~prefix (String.trim raw) with
  | None -> None
  | Some rest ->
      let ok = function 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' | '-' -> true | _ -> false in
      let n = String.length rest in
      let rec run k = if k < n && ok rest.[k] then run (k + 1) else k in
      let k = run 0 in
      if k >= 20 then Some (prefix ^ String.sub rest 0 k ^ "/copy") else None

let links i (e : Edition.t) docs =
  List.filter_map
    (fun d ->
      Option.map
        (fun l -> (d, l))
        (Option.bind (List.assoc_opt (e.lang ^ "/" ^ d.key) i.docs) copy_link))
    docs

(* A family's name or a file's as a CSS string. *)
let css_string s =
  let b = Buffer.create (String.length s + 2) in
  Buffer.add_char b '"';
  String.iter
    (fun c ->
      match c with
      | '"' | '\\' ->
          Buffer.add_char b '\\';
          Buffer.add_char b c
      | c when Char.code c < 0x20 -> ()
      | c -> Buffer.add_char b c)
    s;
  Buffer.add_char b '"';
  Buffer.contents b

let font_faces ?(inline = false) fonts families =
  String.concat ""
    (List.concat_map
       (fun fam ->
         List.map
           (fun (f : Lfm_office.Fonts.face) ->
             Printf.sprintf "@font-face{font-family:%s;font-weight:%d;font-style:%s;src:url(%s)}\n"
               (css_string fam) f.face.weight
               (if f.face.italic then "italic" else "normal")
               (if inline then "data:font/ttf;base64," ^ Lfm_base.Base64.encode f.bytes
                else css_string (Lfm_office.Fonts.folder ^ "/" ^ f.file)))
           (Lfm_office.Fonts.of_family fonts fam))
       families)

let family name generic = if name = "" then generic else css_string name ^ "," ^ generic

let css i (m : T.metrics) =
  let t = i.theme in
  Printf.sprintf
    {|%sbody{font:%.1fpt/1.45 %s;color:%s;margin:0}
section{margin:0}
.kicker{margin:0;font:600 9pt/1 %s;letter-spacing:.08em;text-transform:uppercase;color:%s}
h1{font:%.0fpt/1.1 %s;color:%s;margin:2mm 0 6mm}
h2{font:600 %.1fpt/1.2 %s;color:%s;margin:7mm 0 2mm;break-after:avoid}
p{margin:0 0 2mm}
ul{margin:0;padding-left:5mm}li{margin:1.2mm 0}
.button{display:block;margin:2mm 0 1mm;padding:4mm 6mm;background:%s;color:#fff;text-decoration:none;border-radius:2mm;font-weight:600}
.url{font-size:8pt;color:%s;word-break:break-all;margin:0 0 3mm}
footer{margin-top:10mm;font-size:8.5pt;color:%s}
|}
    (font_faces ~inline:true i.fonts (T.families t))
    t.base (family t.text "serif") t.ink (family t.heading "sans-serif") t.muted (m.h1 *. 1.3)
    (family t.heading "serif") t.accent m.h3 (family t.heading "serif") t.ink t.accent t.muted
    t.muted

let metrics i (e : Edition.t) =
  let t = i.theme in
  T.layout t e.paper
    ~text:(Lfm_office.Fonts.regular i.fonts t.text)
    ~heading:(Lfm_office.Fonts.regular i.fonts t.heading)

let footer i (w : Wording.t) =
  String.concat " \xc2\xb7 "
    (List.filter (( <> ) "")
       [ i.seller; (if i.version = "" then "" else w.version ^ " " ^ i.version) ])

let html i (e : Edition.t) docs =
  let w = Wording.for_lang e.lang in
  let b = Buffer.create 8192 in
  let add fmt = Printf.bprintf b fmt in
  let items l = String.concat "" (List.map (fun t -> "<li>" ^ esc t ^ "</li>") l) in
  let linked = links i e docs in
  add
    {|<!doctype html><html lang="%s"><head><meta charset="utf-8"><title>%s</title><style>%s</style></head><body><section>|}
    (esc e.lang) (esc i.name)
    (css i (metrics i e));
  add {|<p class="kicker">%s</p><h1>%s</h1>|} (esc w.guide_title) (esc i.name);
  add "<h2>%s</h2><ul>%s</ul>" (esc w.documents)
    (items (List.map (fun d -> file_name d.title "docx") docs));
  add "<h2>%s</h2><ul>%s</ul>" (esc w.open_)
    (items [ w.word; (if linked = [] then w.docs else w.docs_copy); w.pages; w.libreoffice ]);
  List.iter
    (fun (d, link) ->
      add {|<a class="button" href="%s">%s: %s</a><p class="url">%s</p>|} (esc link)
        (esc w.docs_link) (esc d.title) (esc link))
    linked;
  add "<h2>%s</h2><ul>%s</ul>" (esc w.fill_title) (items [ w.fill; w.fill_done; w.restyle; w.rows ]);
  add "<h2>%s</h2><p>%s</p>" (esc w.print) (esc (Wording.fill w.print_paper e.paper.label));
  add "<h2>%s</h2><p>%s</p>" (esc w.licence_title) (esc w.licence);
  (match footer i w with "" -> () | f -> add "<footer>%s</footer>" (esc f));
  add "</section></body></html>";
  Buffer.contents b

(* Go's 18 mm on every side. *)
let margins =
  let m = 18. *. 72. /. 25.4 in
  { Lfm_native.Print.top = m; bottom = m; inner = m; outer = m }

let pt mm = mm *. 72. /. 25.4

let print ?(par = Lfm_par.sequential) ~dir ~slug i editions =
  let results =
    Lfm_par.map ~heavy:true par
      (fun ((e : Edition.t), docs) ->
        let html = html i e docs in
        Result.map
          (fun (b : Lfm_native.Print.book) ->
            { file = print_name ~slug e; edition = e; html; pdf = b.pdf; pages = b.pages })
          (Lfm_native.Print.book ~html ~base:dir ~lang:e.lang ~title:i.name ~author:i.seller
             ~size:(pt e.paper.width_mm, pt e.paper.height_mm)
             ~margins ~profile:`Screen ~numbers:false ()))
      editions
  in
  List.fold_right
    (fun r acc ->
      match (r, acc) with Ok g, Ok gs -> Ok (g :: gs) | Error e, _ | _, Error e -> Error e)
    results (Ok [])

(* ── Tests ── *)

let%fixture dir = "testdata/deliver"

let%fixture fonts () =
  fst
    (Lfm_office.Fonts.load
       ~rules:{ Lfm_office.Fonts.fonts = Document_rules.fonts; faces = Document_rules.faces }
       ~dir ~shown:dir)

let%fixture input ?(docs = []) () =
  {
    name = "Allotment Society Kit";
    seller = "Fox & Co";
    version = "2027.1";
    docs;
    theme =
      {
        T.base with
        text = "Lora";
        heading = "Lora";
        accent = "#7A2E2E";
        tint = T.tint "#7A2E2E" 0.9;
      };
    fonts = fonts ();
  }

let%fixture docs =
  [ { key = "invoice"; title = "Invoice" }; { key = "minutes"; title = "Minutes: AGM" } ]

let%fixture master =
  "https://docs.google.com/document/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/edit?usp=sharing"

let%fixture has s sub = Lfm_base.Text.contains s sub

let%test "a copy link is made from an edit address; any other address is none" =
  copy_link master = Some "https://docs.google.com/document/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/copy"
  && copy_link (" " ^ "https://docs.google.com/document/d/1AbCdEfGhIjKlMnOpQrStUvWxYz") <> None
  && copy_link "https://docs.google.com/spreadsheets/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/edit" = None
  && copy_link "https://docs.google.com/document/d/short/edit" = None
  && copy_link "http://docs.google.com/document/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/edit" = None
  && copy_link "" = None

let%test "file names drop what a file system refuses; the guide is named in its language" =
  file_name "Minutes: AGM" "docx" = "Minutes AGM.docx"
  && file_name " /?* " "pdf" = "Document.pdf"
  && zip_name (Edition.make ~lang:"de" Lfm_office.Paper.a4) = "Hier starten.pdf"
  && zip_name (Edition.make ~lang:"pt" Lfm_office.Paper.a4) = "Start here.pdf"
  && print_name ~slug:(slug "Allotment Society Kit")
       (Edition.make ~lang:"en" Lfm_office.Paper.letter)
     = "allotment-society-kit-en-letter-start.pdf"

let%test
    "the guide: documents, the four apps, a copy button per linked document, paper, licence, footer"
    =
  let en = Edition.make ~lang:"en" Lfm_office.Paper.letter in
  let h = html (input ~docs:[ ("en/minutes", master) ] ()) en docs in
  let plain = html (input ()) en docs in
  let pos sub = Option.value (Lfm_base.Text.find h sub) ~default:max_int in
  has h "<li>Invoice.docx</li>" && has h "<li>Minutes AGM.docx</li>" && has h "Make a copy"
  && pos "Pages (Mac, iPad)" < pos {|class="button"|}
  && has h
       {|<a class="button" href="https://docs.google.com/document/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/copy">Make my Google Docs copy: Minutes: AGM</a>|}
  && (not (has h "Make my Google Docs copy: Invoice"))
  && has h "on US Letter paper"
  && has h "<footer>Fox &amp; Co \xc2\xb7 Version 2027.1</footer>"
  && has h
       {|@font-face{font-family:"Lora";font-weight:700;font-style:normal;src:url(data:font/ttf;base64,|}
  && has h "color:#7A2E2E"
  && (not (has plain {|class="button"|}))
  && has plain "upload the .docx to Google Drive"
  && has (html (input ()) (Edition.make ~lang:"de-AT" Lfm_office.Paper.a4) docs) "auf A4;"

let%test
    "each edition's guide prints on its paper in Lora, one or two pages, the same bytes twice \
     [budget 800ms: two PDFs laid out and written twice]" =
  let i = input ~docs:[ ("en/invoice", master) ] () in
  let eds =
    [
      (Edition.make ~lang:"en" Lfm_office.Paper.letter, docs);
      (Edition.make ~lang:"de" Lfm_office.Paper.a4, docs);
    ]
  in
  match (print ~dir ~slug:"kit" i eds, print ~dir ~slug:"kit" i eds) with
  | Ok ([ en; de ] as a), Ok b ->
      Sys.getenv_opt "LFM_KEEP_PICTURES"
      |> Option.iter (fun d ->
          List.iter (fun g -> Lfm_base.Fs.write_atomic (Filename.concat d g.file) g.pdf) a);
      en.file = "kit-en-letter-start.pdf"
      && de.file = "kit-de-a4-start.pdf"
      && String.starts_with ~prefix:"%PDF" en.pdf
      && List.for_all (fun g -> g.pages >= 1 && g.pages <= 2 && has g.pdf "Lora") a
      && has en.pdf "docs.google.com/document/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/copy"
      && (not (has de.pdf "/URI"))
      && List.map (fun g -> g.pdf) a = List.map (fun g -> g.pdf) b
  | Error e, _ | _, Error e ->
      prerr_endline e;
      false
  | _ -> false
