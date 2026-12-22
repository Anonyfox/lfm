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

let slug name = Lfm_base.Slug.make ~max:60 ~fallback:"decks" name
let file_name title ext = Lfm_base.Slug.file_name ~fallback:"Deck" title ext
let zip_name lang = (Wording.for_lang lang).guide_title ^ ".pdf"
let print_name ~slug lang = slug ^ "-" ^ lang ^ "-start.pdf"

let links i lang decks =
  List.filter_map
    (fun d ->
      Option.map
        (fun l -> (d, l))
        (Option.bind
           (List.assoc_opt (lang ^ "/" ^ d.key) i.slides)
           (Lfm_deliver.Google.copy_link Slides)))
    decks

let html ?(paper = Lfm_office.Paper.a4) i ~lang decks =
  let w = Wording.for_lang lang in
  let linked = links i lang decks in
  Lfm_office.Guide.html ~theme:i.theme ~fonts:i.fonts ~paper ~lang ~kicker:w.guide_title
    ~title:i.name
    ~footer:(Lfm_office.Guide.footer ~seller:i.seller ~version:i.version w.version)
    [
      Items
        ( w.decks,
          List.map
            (fun d ->
              file_name d.title "pptx" ^ " \xc2\xb7 "
              ^ Wording.facts w ~slides:d.slides ~minutes:d.minutes ~notes:d.notes
                  ~questions:d.questions ~attendance:d.attendance)
            decks );
      Items
        ( w.open_,
          [
            w.powerpoint;
            (if linked = [] then w.slides else w.slides_copy);
            w.keynote;
            w.libreoffice;
          ] );
      Buttons (List.map (fun (d, link) -> (w.slides_link ^ ": " ^ d.title, link)) linked);
      Items
        ( w.present_title,
          [ w.present; w.prints ]
          @ if List.exists (fun d -> d.attendance) decks then [ w.attendance_guide ] else [] );
      Items (w.fill_title, [ w.fill; w.fill_done; w.restyle; w.new_slide ]);
      Text (w.licence_title, w.licence);
    ]

let print ?par ~dir ~slug i langs =
  let pages =
    List.map (fun (lang, paper, decks) -> (lang, paper, html ~paper i ~lang decks)) langs
  in
  Result.map
    (List.map2
       (fun (lang, _, html) (pdf, pages) ->
         { file = print_name ~slug lang; lang; html; pdf; pages })
       pages)
    (Lfm_office.Guide.print ?par ~theme:i.theme ~fonts:i.fonts ~dir ~title:i.name ~author:i.seller
       pages)

(* ── Tests ── *)

let%fixture dir = "testdata/briefing"
let%fixture in_tree f = Lfm_base.Fs.fixture_tree "testdata/briefing" f

let%fixture fonts () =
  in_tree @@ fun () ->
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
