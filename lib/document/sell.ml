open Lfm_base
module D = Lfm_deliver

type download = { name : string; edition : Edition.t; bytes : string; documents : int }

let zip_name ~slug (e : Edition.t) = slug ^ "-" ^ e.key ^ ".zip"

(* Licence texts are the only entries deflate shrinks; documents, prints and faces go in as they
   are, as Go's archives did, so a buyer's unzip is instant and the bytes never depend on a
   compressor's level. *)
let text name =
  let n = String.lowercase_ascii name in
  not (List.exists (Filename.check_suffix n) [ ".docx"; ".pdf"; ".ttf"; ".otf"; ".jpg"; ".png" ])

let zip ~(edition : Edition.t) ~docx ~pdf ~guide ~fonts ~families =
  let w = Wording.for_lang edition.lang in
  let entries =
    List.map (fun (title, b) -> (Start.file_name title "docx", b)) docx
    @ List.map (fun (title, b) -> (w.pdf_folder ^ "/" ^ Start.file_name title "pdf", b)) pdf
    @ Option.fold ~none:[] ~some:(fun g -> [ (Start.zip_name edition, g) ]) guide
    @ List.concat_map
        (fun fam ->
          List.map
            (fun (f : Lfm_office.Fonts.face) -> (w.fonts_folder ^ "/" ^ f.file, f.bytes))
            (Lfm_office.Fonts.of_family fonts fam))
        (List.sort_uniq compare families)
    @ List.map (fun (n, b) -> (w.fonts_folder ^ "/" ^ n, b)) fonts.licences
  in
  let entries = List.sort (fun (a, _) (b, _) -> compare a b) entries in
  let rec twice = function
    | (a, _) :: ((b, _) :: _ as rest) -> if a = b then Some a else twice rest
    | _ -> None
  in
  match twice entries with
  | Some n -> Error (Printf.sprintf "%s holds %s twice." (Edition.label edition) n)
  | None ->
      let texts = List.filter (fun (n, b) -> text n && b <> "") entries in
      let packed =
        match Lfm_native.Deflate.compress (List.map snd texts) with
        | Ok out when List.length out = List.length texts ->
            List.map2 (fun (n, b) (z, crc) -> (n, (b, z, crc))) texts out
        | _ -> []
      in
      Ok
        (Zip.pack ~date:(2026, 1, 1)
           (List.map
              (fun (n, b) ->
                match List.assoc_opt n packed with
                | Some (raw, z, crc) when String.length z < String.length raw ->
                    Zip.Deflated { name = n; data = z; crc; size = String.length raw }
                | _ -> Zip.File (n, b))
              entries))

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
            (Option.bind (List.assoc_opt (lang ^ "/" ^ d.key) docs) Start.copy_link))
        ds)
    (List.sort (fun (a, _) (b, _) -> compare a b) by_lang)

let page ~lang ~name ~seller ~docs by_lang downloads =
  let w = Wording.for_lang lang in
  let name = if name = "" then w.download else name in
  let links = linked ~docs by_lang in
  D.Download.html
    {
      lang;
      heading = Wording.fill w.heading name;
      title = name;
      subtitle = seller;
      about = [];
      thanks = (if links = [] then w.thanks else w.thanks_links);
      links =
        List.map
          (fun (_, (d : Start.doc), url) ->
            { D.Download.label = w.docs_link ^ ": " ^ d.title; url; note = w.link_note })
          links;
      files =
        List.map
          (fun (d : download) ->
            let ew = Wording.for_lang d.edition.lang in
            {
              D.Download.name = d.name;
              label = Edition.label d.edition;
              note =
                String.concat " \xc2\xb7 "
                  [
                    Wording.fill ew.paper d.edition.paper.label;
                    Wording.count ew d.documents;
                    ".docx, PDF, " ^ ew.fonts;
                  ];
              size = String.length d.bytes;
            })
          downloads;
      keep = w.keep;
    }

(* What the shop guides say of the copy links: as they are, so no guide promises a link that does
   not exist yet. *)
let masters ~linked ~total =
  if total > 0 && linked = total then
    "The start guides carry a Google Docs copy link for every document: keep every master shared \
     as anyone with the link can view, and never edit it after selling, since every later buyer's \
     copy is made from it."
  else if linked = 0 then
    "No Google Docs master is linked yet, so the start guides tell buyers to upload the .docx to \
     Google Drive themselves. Make the masters first (README, Decide once) and compile again, or \
     keep the description free of any copy link."
  else
    Printf.sprintf
      "Only %d of %d documents have a Google Docs master; the start guides offer a copy link for \
       those alone. Make the missing masters first (README, Decide once) and compile again, or \
       promise no copy link in the description."
      linked total

let decide =
  "**Google Docs.** Optional: upload each .docx to Google Drive, open it with Google Docs, share \
   it as anyone with the link: viewer, and paste its address into deliverables.document.docs as \
   \"<language>/<document>\". The start guide then carries a copy link; never edit a master after \
   selling."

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
        notes =
          [
            ( "etsy",
              [
                "Downloads do not open in the Etsy app, which about half of Etsy's buyers use: say \
                 in the description to download the ZIP in a browser.";
                masters;
              ] );
            ("gumroad", [ masters ]);
            ("payhip", [ masters ]);
            ("ko-fi", [ masters ]);
          ];
        decide = [ decide ];
      }
  in
  let at = Diagnostic.file file in
  let refused =
    List.map
      (fun (d : Diagnostic.t) -> Rule.report Document_rules.channels ~at d.message ~fix:d.fix)
      found
    @ List.filter_map
        (fun (i : Pictures.image) ->
          if String.length i.jpeg <= Pictures.max_bytes then None
          else
            Some
              (Rule.report Document_rules.channels ~at
                 (Printf.sprintf "The listing image %s is %s, over the 1 MB shops take." i.name
                    (D.Download.size (String.length i.jpeg)))
                 ~fix:"Report it to lfm with the documents: their images are painted to fit."))
        images
  in
  (out, refused)

(* ── Tests ── *)

let%fixture dir = "testdata/deliver"

let%fixture fonts () =
  fst
    (Lfm_office.Fonts.load
       ~rules:{ Lfm_office.Fonts.fonts = Document_rules.fonts; faces = Document_rules.faces }
       ~dir ~shown:dir)

let%fixture en_a4 () = Edition.make ~lang:"en" Lfm_office.Paper.a4
let%fixture de_a4 () = Edition.make ~lang:"de" Lfm_office.Paper.a4
let%fixture has s sub = Text.contains s sub

let%fixture build ?(docx = [ ("Invoice", "PK docx"); ("Minutes", "PK minutes") ]) e =
  zip ~edition:e ~docx
    ~pdf:(List.map (fun (t, _) -> (t, "%PDF " ^ t)) docx)
    ~guide:(Some "%PDF guide") ~fonts:(fonts ()) ~families:[ "Lora" ]

let%test "an edition's ZIP holds exactly its files, sorted, the same bytes twice" =
  match (build (en_a4 ()), build (en_a4 ()), build (de_a4 ())) with
  | Ok a, Ok b, Ok de -> (
      a = b
      &&
      match (Zip.read a, Zip.read de) with
      | Ok hs, Ok dhs ->
          List.map (fun (h : Zip.header) -> h.name) hs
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
               (fun (h : Zip.header) ->
                 h.made = 20 && h.needed = 20 && h.meth = if h.name = "Fonts/OFL.txt" then 8 else 0)
               hs
          && List.for_all (fun (h : Zip.header) -> Zip.contents h |> Result.is_ok) hs
          && List.mem "Hier starten.pdf" (List.map (fun (h : Zip.header) -> h.name) dhs)
          && List.mem "Schriften/OFL.txt" (List.map (fun (h : Zip.header) -> h.name) dhs)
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
  let p =
    page ~lang:"en" ~name:"Club Kit" ~seller:"Fox & Co" ~docs:linked_docs by_lang (downloads ())
  in
  let pos sub = Option.value (Text.find p sub) ~default:max_int in
  pos "Make my Google Docs copy: Protokoll" < pos "Make my Google Docs copy: Invoice"
  && pos "Make my Google Docs copy: Invoice" < pos "kit-de-a4.zip"
  && (not (has p "copy: Minutes"))
  && has p "https://docs.google.com/document/d/9ZyXwVuTsRqPoNmLkJiHgFeDcBa/copy"
  && has p "EN \xc2\xb7 A4"
  && has p "A4 paper \xc2\xb7 2 documents \xc2\xb7 .docx, PDF, Fonts"
  && has p "A4-Papier \xc2\xb7 2 Dokumente \xc2\xb7 .docx, PDF, Schriften"
  && has p "Make your Google Docs copies"
  && not (has (page ~lang:"en" ~name:"" ~seller:"" ~docs:[] by_lang (downloads ())) "copy")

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
