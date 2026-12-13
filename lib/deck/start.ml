module T = Lfm_office.Theme

type deck = {
  key : string;
  title : string;
  slides : int;
  minutes : int;
  notes : bool;
  questions : int;
  attendance : bool;
}

let deck (d : Source.t) =
  {
    key = d.key;
    title = d.title;
    slides = List.length d.slides;
    minutes = d.minutes;
    notes = List.exists (fun (s : Slide.t) -> s.notes <> []) d.slides;
    questions = Source.quizzes d;
    attendance = d.attendance;
  }

type input = {
  name : string;
  seller : string;
  version : string;
  slides : (string * string) list;
  theme : T.t;
  fonts : Lfm_office.Fonts.t;
}

type guide = { file : string; lang : string; html : string; pdf : string; pages : int }

let esc = Lfm_html.Html.escape_text
let slug name = Lfm_base.Slug.make ~max:60 ~fallback:"decks" name

let file_name title ext =
  let b = Buffer.create (String.length title) in
  String.iter
    (fun c ->
      if Char.code c >= 0x20 && not (String.contains {|/\:*?"<>||} c) then Buffer.add_char b c)
    title;
  let clean = String.trim (Buffer.contents b) in
  (if clean = "" then "Deck" else clean) ^ "." ^ ext

let zip_name lang = (Wording.for_lang lang).guide_title ^ ".pdf"
let print_name ~slug lang = slug ^ "-" ^ lang ^ "-start.pdf"

let copy_link raw =
  let prefix = "https://docs.google.com/presentation/d/" in
  match Lfm_base.Text.drop_prefix ~prefix (String.trim raw) with
  | None -> None
  | Some rest ->
      let ok = function 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' | '-' -> true | _ -> false in
      let n = String.length rest in
      let rec run k = if k < n && ok rest.[k] then run (k + 1) else k in
      let k = run 0 in
      if k >= 20 then Some (prefix ^ String.sub rest 0 k ^ "/copy") else None

let links i lang decks =
  List.filter_map
    (fun d ->
      Option.map
        (fun l -> (d, l))
        (Option.bind (List.assoc_opt (lang ^ "/" ^ d.key) i.slides) copy_link))
    decks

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

(* Go's guide: 11 pt text, a 26 pt title in the accent, 13 pt section heads. *)
let css i =
  let t = i.theme in
  Printf.sprintf
    {|%sbody{font:11pt/1.45 %s;color:%s;margin:0}
section{margin:0}
.kicker{margin:0;font:600 9pt/1 %s;letter-spacing:.08em;text-transform:uppercase;color:%s}
h1{font:26pt/1.1 %s;color:%s;margin:2mm 0 6mm}
h2{font:600 13pt/1.2 %s;color:%s;margin:7mm 0 2mm;break-after:avoid}
p{margin:0 0 2mm}
ul{margin:0;padding-left:5mm}li{margin:1.2mm 0}
.button{display:block;margin:2mm 0 1mm;padding:4mm 6mm;background:%s;color:#fff;text-decoration:none;border-radius:2mm;font-weight:600}
.url{font-size:8pt;color:%s;word-break:break-all;margin:0 0 3mm}
footer{margin-top:10mm;font-size:8.5pt;color:%s}
|}
    (font_faces ~inline:true i.fonts (T.families t))
    (family t.text "serif") t.ink (family t.heading "sans-serif") t.muted (family t.heading "serif")
    t.accent (family t.heading "serif") t.ink t.accent t.muted t.muted

let footer i (w : Wording.t) =
  String.concat " \xc2\xb7 "
    (List.filter (( <> ) "")
       [ i.seller; (if i.version = "" then "" else w.version ^ " " ^ i.version) ])

let html i ~lang decks =
  let w = Wording.for_lang lang in
  let b = Buffer.create 8192 in
  let add fmt = Printf.bprintf b fmt in
  let items l = String.concat "" (List.map (fun t -> "<li>" ^ esc t ^ "</li>") l) in
  let linked = links i lang decks in
  add
    {|<!doctype html><html lang="%s"><head><meta charset="utf-8"><title>%s</title><style>%s</style></head><body><section>|}
    (esc lang) (esc i.name) (css i);
  add {|<p class="kicker">%s</p><h1>%s</h1>|} (esc w.guide_title) (esc i.name);
  add "<h2>%s</h2><ul>%s</ul>" (esc w.decks)
    (items
       (List.map
          (fun d ->
            file_name d.title "pptx" ^ " \xc2\xb7 "
            ^ Wording.facts w ~slides:d.slides ~minutes:d.minutes ~notes:d.notes
                ~questions:d.questions ~attendance:d.attendance)
          decks));
  add "<h2>%s</h2><ul>%s</ul>" (esc w.open_)
    (items
       [ w.powerpoint; (if linked = [] then w.slides else w.slides_copy); w.keynote; w.libreoffice ]);
  List.iter
    (fun (d, link) ->
      add {|<a class="button" href="%s">%s: %s</a><p class="url">%s</p>|} (esc link)
        (esc w.slides_link) (esc d.title) (esc link))
    linked;
  add "<h2>%s</h2><ul>%s</ul>" (esc w.present_title)
    (items
       ([ w.present; w.prints ]
       @ if List.exists (fun d -> d.attendance) decks then [ w.attendance_guide ] else []));
  add "<h2>%s</h2><ul>%s</ul>" (esc w.fill_title)
    (items [ w.fill; w.fill_done; w.restyle; w.new_slide ]);
  add "<h2>%s</h2><p>%s</p>" (esc w.licence_title) (esc w.licence);
  (match footer i w with "" -> () | f -> add "<footer>%s</footer>" (esc f));
  add "</section></body></html>";
  Buffer.contents b

(* Go's 18 mm on every side. *)
let margins =
  let m = 18. *. 72. /. 25.4 in
  { Lfm_native.Print.top = m; bottom = m; inner = m; outer = m }

let pt mm = mm *. 72. /. 25.4

let print ?(par = Lfm_par.sequential) ~dir ~slug i langs =
  let results =
    Lfm_par.map ~heavy:true par
      (fun (lang, (paper : Lfm_office.Paper.t), decks) ->
        let html = html i ~lang decks in
        Result.map
          (fun (b : Lfm_native.Print.book) ->
            { file = print_name ~slug lang; lang; html; pdf = b.pdf; pages = b.pages })
          (Lfm_native.Print.book ~html ~base:dir ~lang ~title:i.name ~author:i.seller
             ~size:(pt paper.width_mm, pt paper.height_mm)
             ~margins ~profile:`Screen ~numbers:false ()))
      langs
  in
  List.fold_right
    (fun r acc ->
      match (r, acc) with Ok g, Ok gs -> Ok (g :: gs) | Error e, _ | _, Error e -> Error e)
    results (Ok [])

(* ── Tests ── *)

let%fixture dir = "testdata/briefing"

let%fixture fonts () =
  fst
    (Lfm_office.Fonts.load
       ~rules:{ Lfm_office.Fonts.fonts = Deck_rules.fonts; faces = Deck_rules.faces }
       ~dir ~shown:dir)

let%fixture input ?(slides = []) () =
  {
    name = "Fire Safety Briefing";
    seller = "Fox & Co";
    version = "2027.1";
    slides;
    theme =
      {
        T.base with
        text = "Lora";
        heading = "Lora";
        accent = "#9C3B22";
        tint = T.tint "#9C3B22" 0.9;
      };
    fonts = fonts ();
  }

let%fixture decks =
  [
    {
      key = "briefing";
      title = "Fire Safety";
      slides = 11;
      minutes = 15;
      notes = true;
      questions = 2;
      attendance = true;
    };
    {
      key = "drill";
      title = "Drill: Night";
      slides = 4;
      minutes = 0;
      notes = false;
      questions = 0;
      attendance = false;
    };
  ]

let%fixture master =
  "https://docs.google.com/presentation/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/edit?usp=sharing"

let%fixture has s sub = Lfm_base.Text.contains s sub

let%test "a copy link is made from a presentation address; any other address is none" =
  copy_link master = Some "https://docs.google.com/presentation/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/copy"
  && copy_link "https://docs.google.com/document/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/edit" = None
  && copy_link "https://docs.google.com/presentation/d/short/edit" = None
  && copy_link "" = None

let%test "file names drop what a file system refuses; the guide is named in its language" =
  file_name "Drill: Night" "pptx" = "Drill Night.pptx"
  && file_name " /?* " "pdf" = "Deck.pdf"
  && zip_name "de" = "Hier starten.pdf"
  && zip_name "pt" = "Start here.pdf"
  && print_name ~slug:(slug "Fire Safety Briefing") "en" = "fire-safety-briefing-en-start.pdf"

let%test "the guide: decks with their facts, the four apps, a copy button per linked deck, licence"
    =
  let h = html (input ~slides:[ ("en/drill", master) ] ()) ~lang:"en" decks in
  let plain = html (input ()) ~lang:"en" decks in
  let pos sub = Option.value (Lfm_base.Text.find h sub) ~default:max_int in
  has h
    "<li>Fire Safety.pptx \xc2\xb7 11 slides, 15 minutes, speaker notes, 2 quiz questions, \
     attendance sheet</li>"
  && has h "have each participant sign it"
  && (not (has (html (input ()) ~lang:"en" [ List.nth decks 1 ]) "participant"))
  && has (html (input ()) ~lang:"de" decks) "Unterweisungsnachweis im Ordner PDF"
  && has h "<li>Drill Night.pptx \xc2\xb7 4 slides</li>"
  && has h "Make a copy"
  && pos "LibreOffice Impress" < pos {|class="button"|}
  && has h
       {|<a class="button" href="https://docs.google.com/presentation/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/copy">Make my Google Slides copy: Drill: Night</a>|}
  && (not (has h "copy: Fire Safety"))
  && has h "Presenter view" && has h "Slide Master"
  && has h "<footer>Fox &amp; Co \xc2\xb7 Version 2027.1</footer>"
  && has h "color:#9C3B22"
  && (not (has plain {|class="button"|}))
  && has plain "upload the .pptx to Google Drive"
  && has (html (input ()) ~lang:"de-AT" decks) "Referentenansicht"

let%test
    "each language's guide prints on its paper in Lora, one or two pages, the same bytes twice \
     [budget 800ms: two PDFs laid out and written twice]" =
  let i = input ~slides:[ ("en/briefing", master) ] () in
  let langs = [ ("en", Lfm_office.Paper.letter, decks); ("de", Lfm_office.Paper.a4, decks) ] in
  match (print ~dir ~slug:"kit" i langs, print ~dir ~slug:"kit" i langs) with
  | Ok ([ en; de ] as a), Ok b ->
      en.file = "kit-en-start.pdf" && de.file = "kit-de-start.pdf"
      && String.starts_with ~prefix:"%PDF" en.pdf
      && List.for_all (fun g -> g.pages >= 1 && g.pages <= 2 && has g.pdf "Lora") a
      && has en.pdf "docs.google.com/presentation/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/copy"
      && (not (has de.pdf "/URI"))
      && List.map (fun g -> g.pdf) a = List.map (fun g -> g.pdf) b
  | Error e, _ | _, Error e ->
      prerr_endline e;
      false
  | _ -> false
