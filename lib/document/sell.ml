module D = Lfm_deliver

type download = { name : string; edition : Edition.t; bytes : string; documents : int }

let zip_name ~slug (e : Edition.t) = slug ^ "-" ^ e.key ^ ".zip"

let zip ~(edition : Edition.t) ~docx ~pdf ~guide ~fonts ~families =
  let w = Wording.for_lang edition.lang in
  let entries =
    List.map (fun (title, b) -> (Start.file_name title "docx", b)) docx
    @ List.map (fun (title, b) -> (w.pdf_folder ^ "/" ^ Start.file_name title "pdf", b)) pdf
    @ Option.fold ~none:[] ~some:(fun g -> [ (Start.zip_name edition, g) ]) guide
    @ Lfm_office.Fonts.files fonts ~folder:w.fonts_folder families
  in
  match D.Archive.zip entries with
  | Ok z -> Ok z
  | Error n -> Error (Printf.sprintf "%s holds %s twice." (Edition.label edition) n)

let editions_line sep (editions : Edition.t list) =
  String.concat sep
    (List.map (fun (e : Edition.t) -> String.uppercase_ascii e.lang ^ " " ^ e.paper.label) editions)

let facts ~lang ~titles ~families editions =
  let w = Wording.for_lang lang in
  [
    Wording.count w (List.length titles) ^ ": " ^ String.concat ", " titles;
    w.works_with ^ ": Word, Google Docs, Pages, LibreOffice";
    Wording.fill w.editions (editions_line ", " editions) ^ "; " ^ w.zip;
    w.fonts_included ^ ": "
    ^ String.concat ", " (List.sort_uniq compare families)
    ^ " (SIL Open Font License)";
  ]

(* Every document with a linked master, languages sorted: (language, document, copy link). *)
let linked ~docs by_lang =
  List.concat_map
    (fun (lang, ds) ->
      List.filter_map
        (fun (d : Start.doc) ->
          Option.map
            (fun l -> (lang, d, l))
            (Option.bind
               (List.assoc_opt (lang ^ "/" ^ d.key) docs)
               (Lfm_deliver.Google.copy_link Docs)))
        ds)
    (List.sort (fun (a, _) (b, _) -> compare a b) by_lang)

let goods ~lang ~name ~seller ~version ~facts ~cover ~images ~docs by_lang downloads =
  let w = Wording.for_lang lang in
  let name = if name = "" then w.download else name in
  let links = linked ~docs by_lang in
  D.Goods.v ~name ~byline:seller ~version ~facts ~cover ~images ~summary:(String.concat ". " facts)
    ~thanks:(if links = [] then "" else w.thanks_links)
    ~links:
      (List.map
         (fun (_, (d : Start.doc), url) ->
           { D.Download.label = w.docs_link ^ ": " ^ d.title; url; note = w.link_note })
         links)
    (List.map
       (fun (d : download) ->
         let ew = Wording.for_lang d.edition.lang in
         {
           D.Goods.name = d.name;
           bytes = d.bytes;
           label = Edition.label d.edition;
           note =
             String.concat " \xc2\xb7 "
               [
                 Wording.fill ew.paper d.edition.paper.label;
                 Wording.count ew d.documents;
                 ".docx, PDF, " ^ ew.fonts;
               ];
         })
       downloads)

let masters ~linked ~total = D.Masters.note ~app:Docs ~ext:".docx" ~noun:"documents" ~linked ~total

let decide =
  D.Masters.decide ~app:Docs ~ext:".docx" ~key:"deliverables.document.docs"
    ~example:"<language>/<document>"

let package ~file ~name ~listing ~facts ~images ~docs by_lang downloads =
  let masters =
    masters
      ~linked:(List.length (linked ~docs by_lang))
      ~total:(List.fold_left (fun n (_, ds) -> n + List.length ds) 0 by_lang)
  in
  let out, found =
    D.Shops.pack ~file
      {
        name = (if name = "" then "Documents" else name);
        source = "deliverables/document";
        listing;
        files = List.map (fun (d : download) -> (d.name, d.bytes)) downloads;
        groups = [];
        images = List.map (fun (i : Pictures.image) -> (i.name, i.jpeg)) images;
        facts;
        external_links = [];
        notes = D.Shops.everywhere [ masters ];
        decide = [ decide ];
      }
  in
  (out, found)

(* ── Tests ── *)

let%fixture dir = "testdata/deliver"
let%fixture in_tree f = Lfm_base.Fs.fixture_tree "testdata" f

let%fixture fonts () =
  in_tree @@ fun () ->
  fst
    (Lfm_office.Fonts.load
       ~rules:{ Lfm_office.Fonts.fonts = Document_rules.fonts; faces = Document_rules.faces }
       ~dir ~shown:dir)

let%fixture en_a4 () = Edition.make ~lang:"en" Lfm_office.Paper.a4
let%fixture de_a4 () = Edition.make ~lang:"de" Lfm_office.Paper.a4
let%fixture has s sub = Lfm_base.Text.contains s sub

let%fixture build ?(docx = [ ("Invoice", "PK docx"); ("Minutes", "PK minutes") ]) e =
  zip ~edition:e ~docx
    ~pdf:(List.map (fun (t, _) -> (t, "%PDF " ^ t)) docx)
    ~guide:(Some "%PDF guide") ~fonts:(fonts ()) ~families:[ "Lora" ]

let%test "an edition's ZIP holds exactly its files, sorted, the same bytes twice" =
  match (build (en_a4 ()), build (en_a4 ()), build (de_a4 ())) with
  | Ok a, Ok b, Ok de -> (
      a = b
      &&
      match (Lfm_base.Zip.read a, Lfm_base.Zip.read de) with
      | Ok hs, Ok dhs ->
          List.map (fun (h : Lfm_base.Zip.header) -> h.name) hs
          = [
              "Fonts/Lora-Bold.ttf";
              "Fonts/Lora-Regular.ttf";
              "Fonts/OFL.txt";
              "Invoice.docx";
              "Minutes.docx";
              "PDF/Invoice.pdf";
              "PDF/Minutes.pdf";
              "Start here.pdf";
            ]
          && List.for_all
               (fun (h : Lfm_base.Zip.header) ->
                 h.made = 20 && h.needed = 20 && h.meth = if h.name = "Fonts/OFL.txt" then 8 else 0)
               hs
          && List.for_all
               (fun (h : Lfm_base.Zip.header) -> Lfm_base.Zip.contents h |> Result.is_ok)
               hs
          && List.mem "Hier starten.pdf" (List.map (fun (h : Lfm_base.Zip.header) -> h.name) dhs)
          && List.mem "Schriften/OFL.txt" (List.map (fun (h : Lfm_base.Zip.header) -> h.name) dhs)
      | _ -> false)
  | _ -> false

let%test "two documents with one title are an error, not an overwrite" =
  match build ~docx:[ ("Invoice", "a"); ("Invoice", "b") ] (en_a4 ()) with
  | Error m -> has m "Invoice.docx"
  | Ok _ -> false

let%fixture by_lang =
  [
    ("en", [ { Start.key = "invoice"; title = "Invoice" }; { key = "minutes"; title = "Minutes" } ]);
    ( "de",
      [ { Start.key = "invoice"; title = "Rechnung" }; { key = "minutes"; title = "Protokoll" } ] );
  ]

let%fixture linked_docs =
  [
    ("en/invoice", "https://docs.google.com/document/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/edit");
    ("de/minutes", "https://docs.google.com/document/d/9ZyXwVuTsRqPoNmLkJiHgFeDcBa/edit");
    ("en/minutes", "https://example.com/not-a-doc");
  ]

let%fixture downloads () =
  [
    { name = "kit-de-a4.zip"; edition = de_a4 (); bytes = "PK"; documents = 2 };
    { name = "kit-en-a4.zip"; edition = en_a4 (); bytes = "PK"; documents = 2 };
  ]

let%test
    "the download page: copy links first, languages sorted, then a ZIP per edition with its note" =
  let page ~name ~seller ~docs =
    List.assoc "p/index.html"
      (D.Goods.sold ~lang:"en" ~path:"p"
         (goods ~lang:"en" ~name ~seller ~version:"" ~facts:[]
            ~cover:(fun () -> None)
            ~images:[] ~docs by_lang (downloads ())))
  in
  let p = page ~name:"Club Kit" ~seller:"Fox & Co" ~docs:linked_docs in
  let pos sub = Option.value (Lfm_base.Text.find p sub) ~default:max_int in
  pos "Make my Google Docs copy: Protokoll" < pos "Make my Google Docs copy: Invoice"
  && pos "Make my Google Docs copy: Invoice" < pos "kit-de-a4.zip"
  && (not (has p "copy: Minutes"))
  && has p "https://docs.google.com/document/d/9ZyXwVuTsRqPoNmLkJiHgFeDcBa/copy"
  && has p "EN \xc2\xb7 A4"
  && has p "A4 paper \xc2\xb7 2 documents \xc2\xb7 .docx, PDF, Fonts"
  && has p "A4-Papier \xc2\xb7 2 Dokumente \xc2\xb7 .docx, PDF, Schriften"
  && has p "Make your Google Docs copies"
  && not (has (page ~name:"" ~seller:"" ~docs:[]) "copy")

let%test "the facts: documents, apps, editions, fonts in the listing's language" =
  facts ~lang:"en" ~titles:[ "Invoice"; "Minutes" ] ~families:[ "Lora" ]
    [ Edition.make ~lang:"en" Lfm_office.Paper.letter; en_a4 () ]
  = [
      "2 documents: Invoice, Minutes";
      "Works with: Word, Google Docs, Pages, LibreOffice";
      "Editions: EN US Letter, EN A4; one ZIP per edition";
      "Fonts included: Lora (SIL Open Font License)";
    ]
  && List.hd (facts ~lang:"de" ~titles:[ "Rechnung" ] ~families:[ "Lora" ] [ de_a4 () ])
     = "1 Dokument: Rechnung"

let%test
    "the shop package: the ZIPs as Etsy's files, the Google Docs step and what the guides carry" =
  let pack docs =
    package ~file:"listing.md" ~name:"Club Kit" ~listing:None ~facts:[ "2 documents" ]
      ~images:[ { Pictures.name = "01-invoice.jpg"; jpeg = "jpg" } ]
      ~docs by_lang (downloads ())
  in
  let out, refused = pack linked_docs and none, _ = pack [] in
  let etsy = List.assoc "stores/etsy.md" out in
  refused = []
  && List.mem_assoc "kit-en-a4.zip" out
  && has etsy "[`kit-en-a4.zip`]" && has etsy "Etsy app" && has etsy "Only 2 of 4 documents"
  && has (List.assoc "README.md" out) "deliverables.document.docs"
  && has (List.assoc "stores/etsy.md" none) "No Google Docs master is linked yet"
