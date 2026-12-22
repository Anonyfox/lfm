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

let slug name = Lfm_base.Slug.make ~max:60 ~fallback:"documents" name
let file_name title ext = Lfm_base.Slug.file_name ~fallback:"Document" title ext
let zip_name (e : Edition.t) = (Wording.for_lang e.lang).guide_title ^ ".pdf"
let print_name ~slug (e : Edition.t) = slug ^ "-" ^ e.key ^ "-start.pdf"

let links i (e : Edition.t) docs =
  List.filter_map
    (fun d ->
      Option.map
        (fun l -> (d, l))
        (Option.bind
           (List.assoc_opt (e.lang ^ "/" ^ d.key) i.docs)
           (Lfm_deliver.Google.copy_link Docs)))
    docs

let html i (e : Edition.t) docs =
  let w = Wording.for_lang e.lang in
  let linked = links i e docs in
  Lfm_office.Guide.html ~theme:i.theme ~fonts:i.fonts ~paper:e.paper ~lang:e.lang
    ~kicker:w.guide_title ~title:i.name
    ~footer:(Lfm_office.Guide.footer ~seller:i.seller ~version:i.version w.version)
    [
      Items (w.documents, List.map (fun d -> file_name d.title "docx") docs);
      Items
        (w.open_, [ w.word; (if linked = [] then w.docs else w.docs_copy); w.pages; w.libreoffice ]);
      Buttons (List.map (fun (d, link) -> (w.docs_link ^ ": " ^ d.title, link)) linked);
      Items (w.fill_title, [ w.fill; w.fill_done; w.restyle; w.rows ]);
      Text (w.print, Wording.fill w.print_paper e.paper.label);
      Text (w.licence_title, w.licence);
    ]

let print ?par ~dir ~slug i editions =
  let pages = List.map (fun ((e : Edition.t), docs) -> (e, html i e docs)) editions in
  Result.map
    (List.map2
       (fun ((e : Edition.t), html) (pdf, pages) ->
         { file = print_name ~slug e; edition = e; html; pdf; pages })
       pages)
    (Lfm_office.Guide.print ?par ~theme:i.theme ~fonts:i.fonts ~dir ~title:i.name ~author:i.seller
       (List.map (fun ((e : Edition.t), html) -> (e.lang, e.paper, html)) pages))

(* ── Tests ── *)

let%fixture dir = "testdata/deliver"
let%fixture in_tree f = Lfm_base.Fs.fixture_tree "testdata" f

let%fixture fonts () =
  in_tree @@ fun () ->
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
  && has h {|@font-face{font-family:"Lora";src:url("fonts/|}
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
