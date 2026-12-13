open Lfm_base
module D = Lfm_deliver

type download = { name : string; lang : string; bytes : string; decks : int }

let zip_name ~slug lang = slug ^ "-" ^ lang ^ ".zip"

let prints ~lang ~title (p : Prints.t) =
  let w = Wording.for_lang lang in
  let named what (paper : Lfm_office.Paper.t) =
    Start.file_name (title ^ " - " ^ what ^ " (" ^ paper.label ^ ")") "pdf"
  in
  (Start.file_name title "pdf", p.slides.bytes)
  :: List.map (fun (paper, (pdf : Prints.pdf)) -> (named w.notes_file paper, pdf.bytes)) p.notes
  @ List.map (fun (paper, (pdf : Prints.pdf)) -> (named w.quiz_file paper, pdf.bytes)) p.quiz
  @ List.map
      (fun (paper, (pdf : Prints.pdf)) -> (named w.attendance_file paper, pdf.bytes))
      p.attendance

(* Licence texts are the only entries deflate shrinks; decks, prints and faces go in as they are,
   as Go's archives did, so a buyer's unzip is instant and the bytes never depend on a compressor's
   level. *)
let text name =
  let n = String.lowercase_ascii name in
  not (List.exists (Filename.check_suffix n) [ ".pptx"; ".pdf"; ".ttf"; ".otf"; ".jpg"; ".png" ])

let zip ~lang ~pptx ~pdf ~guide ~fonts ~families =
  let w = Wording.for_lang lang in
  let entries =
    List.map (fun (title, b) -> (Start.file_name title "pptx", b)) pptx
    @ List.map (fun (n, b) -> (w.pdf_folder ^ "/" ^ n, b)) pdf
    @ Option.fold ~none:[] ~some:(fun g -> [ (Start.zip_name lang, g) ]) guide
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
  | Some n -> Error (Printf.sprintf "%s holds %s twice." (String.uppercase_ascii lang) n)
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

let facts ~lang ~(decks : Start.deck list) ~families ~langs =
  let w = Wording.for_lang lang in
  [
    Wording.count w (List.length decks)
    ^ ": "
    ^ String.concat "; "
        (List.map
           (fun (d : Start.deck) ->
             d.title ^ " ("
             ^ Wording.facts w ~slides:d.slides ~minutes:d.minutes ~notes:d.notes
                 ~questions:d.questions ~attendance:d.attendance
             ^ ")")
           decks);
    w.works_with ^ ": PowerPoint, Google Slides, Keynote, LibreOffice";
    Wording.fill w.languages
      (String.concat ", " (List.map String.uppercase_ascii (List.sort_uniq compare langs)))
    ^ "; " ^ w.zip;
    w.fonts_included ^ ": "
    ^ String.concat ", " (List.sort_uniq compare families)
    ^ " (SIL Open Font License)";
  ]

(* Every deck with a linked master, languages sorted: (language, deck, copy link). *)
let linked ~slides by_lang =
  List.concat_map
    (fun (lang, ds) ->
      List.filter_map
        (fun (d : Start.deck) ->
          Option.map
            (fun l -> (lang, d, l))
            (Option.bind (List.assoc_opt (lang ^ "/" ^ d.key) slides) Start.copy_link))
        ds)
    (List.sort (fun (a, _) (b, _) -> compare a b) by_lang)

let page ~lang ~name ~seller ~slides by_lang downloads =
  let w = Wording.for_lang lang in
  let name = if name = "" then w.download else name in
  let links = linked ~slides by_lang in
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
          (fun (_, (d : Start.deck), url) ->
            { D.Download.label = w.slides_link ^ ": " ^ d.title; url; note = w.link_note })
          links;
      files =
        List.map
          (fun (d : download) ->
            let lw = Wording.for_lang d.lang in
            {
              D.Download.name = d.name;
              label = String.uppercase_ascii d.lang;
              note =
                String.concat " \xc2\xb7 "
                  [ Wording.count lw d.decks; ".pptx, PDF, " ^ lw.fonts_folder ];
              size = String.length d.bytes;
            })
          downloads;
      keep = w.keep;
    }

(* What the shop guides say of the copy links: as they are, so no guide promises a link that does
   not exist yet. *)
let masters ~linked ~total =
  if total > 0 && linked = total then
    "The start guides carry a Google Slides copy link for every deck: keep every master shared as \
     anyone with the link can view, and never edit it after selling, since every later buyer's \
     copy is made from it."
  else if linked = 0 then
    "No Google Slides master is linked yet, so the start guides tell buyers to upload the .pptx to \
     Google Drive themselves. Make the masters first (README, Decide once) and compile again, or \
     keep the description free of any copy link."
  else
    Printf.sprintf
      "Only %d of %d decks have a Google Slides master; the start guides offer a copy link for \
       those alone. Make the missing masters first (README, Decide once) and compile again, or \
       promise no copy link in the description."
      linked total

let decide =
  "**Google Slides.** Optional: upload each .pptx to Google Drive, open it with Google Slides, \
   share it as anyone with the link: viewer, and paste its address into deliverables.deck.slides \
   as \"<language>/<deck>\". The start guide then carries a copy link; never edit a master after \
   selling."

let package ~file ~name ~listing ~facts ~images ~slides by_lang downloads =
  let masters =
    masters
      ~linked:(List.length (linked ~slides by_lang))
      ~total:(List.fold_left (fun n (_, ds) -> n + List.length ds) 0 by_lang)
  in
  let out, found =
    D.Shops.pack ~file
      {
        name = (if name = "" then "Decks" else name);
        source = "deliverables/deck";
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
      (fun (d : Diagnostic.t) -> Rule.report Deck_rules.channels ~at d.message ~fix:d.fix)
      found
    @ List.filter_map
        (fun (i : Pictures.image) ->
          if String.length i.jpeg <= Pictures.max_bytes then None
          else
            Some
              (Rule.report Deck_rules.channels ~at
                 (Printf.sprintf "The listing image %s is %s, over the 1 MB shops take." i.name
                    (D.Download.size (String.length i.jpeg)))
                 ~fix:"Report it to lfm with the decks: their images are painted to fit."))
        images
  in
  (out, refused)

(* ── Tests ── *)

let%fixture dir = "testdata/briefing"

let%fixture fonts () =
  fst
    (Lfm_office.Fonts.load
       ~rules:{ Lfm_office.Fonts.fonts = Deck_rules.fonts; faces = Deck_rules.faces }
       ~dir ~shown:dir)

let%fixture has s sub = Text.contains s sub
let%fixture pdf bytes = { Prints.bytes; pages = 1; width = 960.; height = 540.; scale = 1. }

let%fixture printed ?(quiz = true) () =
  {
    Prints.slides = pdf "%PDF slides";
    notes =
      [ (Lfm_office.Paper.letter, pdf "%PDF notes L"); (Lfm_office.Paper.a4, pdf "%PDF notes A4") ];
    quiz = (if quiz then [ (Lfm_office.Paper.a4, pdf "%PDF quiz") ] else []);
    attendance = (if quiz then [ (Lfm_office.Paper.a4, pdf "%PDF attendance") ] else []);
    slide_shot = "";
    notes_shot = "";
  }

let%test "the prints are named by title, kind and paper in the deck's language" =
  List.map fst (prints ~lang:"en" ~title:"Fire Safety" (printed ()))
  = [
      "Fire Safety.pdf";
      "Fire Safety - Notes (US Letter).pdf";
      "Fire Safety - Notes (A4).pdf";
      "Fire Safety - Quiz (A4).pdf";
      "Fire Safety - Attendance (A4).pdf";
    ]
  && List.map fst (prints ~lang:"de" ~title:"Brandschutz: Basis" (printed ~quiz:false ()))
     = [
         "Brandschutz Basis.pdf";
         "Brandschutz Basis - Sprechernotizen (US Letter).pdf";
         "Brandschutz Basis - Sprechernotizen (A4).pdf";
       ]

let%fixture build ?(pptx = [ ("Fire Safety", "PK pptx") ]) lang =
  zip ~lang ~pptx
    ~pdf:(List.concat_map (fun (t, _) -> prints ~lang ~title:t (printed ())) pptx)
    ~guide:(Some "%PDF guide") ~fonts:(fonts ()) ~families:[ "Lora" ]

let%test "a language's ZIP holds exactly its files, sorted, the same bytes twice" =
  match (build "en", build "en", build "de") with
  | Ok a, Ok b, Ok de -> (
      a = b
      &&
      match (Zip.read a, Zip.read de) with
      | Ok hs, Ok dhs ->
          List.map (fun (h : Zip.header) -> h.name) hs
          = [
              "Fire Safety.pptx";
              "Fonts/Lora-Bold.ttf";
              "Fonts/Lora-BoldItalic.ttf";
              "Fonts/Lora-Italic.ttf";
              "Fonts/Lora-Regular.ttf";
              "Fonts/OFL.txt";
              "PDF/Fire Safety - Attendance (A4).pdf";
              "PDF/Fire Safety - Notes (A4).pdf";
              "PDF/Fire Safety - Notes (US Letter).pdf";
              "PDF/Fire Safety - Quiz (A4).pdf";
              "PDF/Fire Safety.pdf";
              "Start here.pdf";
            ]
          && List.for_all
               (fun (h : Zip.header) ->
                 h.made = 20 && h.needed = 20 && h.meth = if h.name = "Fonts/OFL.txt" then 8 else 0)
               hs
          && List.for_all (fun (h : Zip.header) -> Zip.contents h |> Result.is_ok) hs
          && List.mem "Hier starten.pdf" (List.map (fun (h : Zip.header) -> h.name) dhs)
          && List.mem "PDF/Fire Safety - Unterweisungsnachweis (A4).pdf"
               (List.map (fun (h : Zip.header) -> h.name) dhs)
          && List.mem "Schriften/OFL.txt" (List.map (fun (h : Zip.header) -> h.name) dhs)
      | _ -> false)
  | _ -> false

let%test "two decks with one title are an error, not an overwrite" =
  match build ~pptx:[ ("Fire Safety", "a"); ("Fire Safety", "b") ] "en" with
  | Error m -> has m "Fire Safety"
  | Ok _ -> false

let%fixture deck ?(slides = 11) ?(attendance = false) key title =
  { Start.key; title; slides; minutes = 15; notes = true; questions = 2; attendance }

let%fixture by_lang () =
  [
    ("en", [ deck "briefing" "Fire Safety"; deck "drill" "Drill" ]);
    ("de", [ deck "briefing" "Brandschutz"; deck "drill" "Übung" ]);
  ]

let%fixture linked_slides =
  [
    ("en/briefing", "https://docs.google.com/presentation/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/edit");
    ("de/drill", "https://docs.google.com/presentation/d/9ZyXwVuTsRqPoNmLkJiHgFeDcBa/edit");
    ("en/drill", "https://example.com/not-a-deck");
  ]

let%fixture downloads =
  [
    { name = "kit-de.zip"; lang = "de"; bytes = "PK"; decks = 2 };
    { name = "kit-en.zip"; lang = "en"; bytes = "PK"; decks = 1 };
  ]

let%test "the download page: copy links first, languages sorted, then a ZIP per language" =
  let p =
    page ~lang:"en" ~name:"Kit" ~seller:"Fox & Co" ~slides:linked_slides (by_lang ()) downloads
  in
  let pos sub = Option.value (Text.find p sub) ~default:max_int in
  pos "Make my Google Slides copy: \xc3\x9cbung" < pos "Make my Google Slides copy: Fire Safety"
  && pos "Make my Google Slides copy: Fire Safety" < pos "kit-de.zip"
  && (not (has p "copy: Drill"))
  && has p "https://docs.google.com/presentation/d/9ZyXwVuTsRqPoNmLkJiHgFeDcBa/copy"
  && has p "1 deck \xc2\xb7 .pptx, PDF, Fonts"
  && has p "2 Pr\xc3\xa4sentationen \xc2\xb7 .pptx, PDF, Schriften"
  && has p "Make your Google Slides copies"
  && not (has (page ~lang:"en" ~name:"" ~seller:"" ~slides:[] (by_lang ()) downloads) "copy")

let%test "the facts: decks with theirs, apps, languages, fonts in the listing's language" =
  facts ~lang:"en"
    ~decks:[ deck "briefing" "Fire Safety Briefing" ]
    ~families:[ "Lora" ] ~langs:[ "en"; "de" ]
  = [
      "1 deck: Fire Safety Briefing (11 slides, 15 minutes, speaker notes, 2 quiz questions)";
      "Works with: PowerPoint, Google Slides, Keynote, LibreOffice";
      "Languages: DE, EN; one ZIP per language";
      "Fonts included: Lora (SIL Open Font License)";
    ]
  && List.hd (facts ~lang:"de" ~decks:[ deck ~slides:1 "b" "Brandschutz" ] ~families:[] ~langs:[])
     = "1 Präsentation: Brandschutz (1 Folie, 15 Minuten, Sprechernotizen, 2 Quizfragen)"
  && List.hd
       (facts ~lang:"en" ~decks:[ deck ~attendance:true "b" "Fire Safety" ] ~families:[] ~langs:[])
     = "1 deck: Fire Safety (11 slides, 15 minutes, speaker notes, 2 quiz questions, attendance \
        sheet)"

let%test "the shop package: the ZIPs as Etsy's files, the Google Slides step and what guides carry"
    =
  let pack slides =
    package ~file:"listing.md" ~name:"Kit" ~listing:None ~facts:[ "1 deck" ]
      ~images:[ { Pictures.name = "01-fire-safety.jpg"; jpeg = "jpg" } ]
      ~slides (by_lang ()) downloads
  in
  let out, refused = pack linked_slides and none, _ = pack [] in
  let etsy = List.assoc "stores/etsy.md" out in
  refused = [] && List.mem_assoc "kit-en.zip" out && has etsy "[`kit-en.zip`]"
  && has etsy "Etsy app" && has etsy "Only 2 of 4 decks"
  && has (List.assoc "README.md" out) "deliverables.deck.slides"
  && has (List.assoc "stores/etsy.md" none) "No Google Slides master is linked yet"
