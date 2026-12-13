open Lfm_base
module W = Workbook
module D = Lfm_deliver

type kind = Blank | Example | Start
type download = { name : string; edition : W.edition; kind : kind; bytes : string }

let facts ~lang ~formulas (editions : W.edition list) (first : Layout.t) =
  let w = Wording.for_lang lang in
  let visible =
    List.filter_map (fun (l : Layout.sheet) -> if l.hidden then None else Some l.name) first.sheets
  in
  [
    Wording.fill w.tabs (string_of_int (List.length visible)) ^ ": " ^ String.concat ", " visible;
    Wording.fill w.formulas (string_of_int formulas);
    w.works_with ^ ": Google Sheets, Excel 2016+, LibreOffice";
    Wording.fill w.editions
      (String.concat ", "
         (List.map
            (fun (e : W.edition) -> String.uppercase_ascii e.key ^ " (" ^ e.currency ^ ")")
            editions));
  ]

let page ~lang ~name ~version ~sheets (editions : W.edition list) downloads =
  let w = Wording.for_lang lang in
  let several = List.length editions > 1 in
  let by_edition label (e : W.edition) =
    if several then label ^ " " ^ String.uppercase_ascii e.key else label
  in
  let name = if name = "" then "Spreadsheet" else name in
  D.Download.html
    {
      lang;
      heading = "Download: " ^ name;
      title = name;
      subtitle = (if version = "" then "" else w.version ^ " " ^ version);
      thanks = w.thanks;
      links =
        List.filter_map
          (fun (e : W.edition) ->
            Option.map
              (fun url ->
                {
                  D.Download.label =
                    (if several then w.copy_button ^ " (" ^ String.uppercase_ascii e.key ^ ")"
                     else w.copy_button);
                  url;
                  note = w.sheets_note;
                })
              (Option.bind (List.assoc_opt e.key sheets) Google.copy_link))
          editions;
      files =
        List.map
          (fun (d : download) ->
            let label, note =
              match d.kind with
              | Blank -> (by_edition w.excel_label d.edition, w.blank_note)
              | Example ->
                  (by_edition w.excel_label d.edition ^ " " ^ w.example_label, w.example_note)
              | Start -> (by_edition w.start_label d.edition ^ " (PDF)", w.start_note)
            in
            { D.Download.name = d.name; label; note; size = String.length d.bytes })
          downloads;
      keep = w.keep;
    }

let masters =
  "The start guides carry each edition's Google Sheets copy link: keep every master shared as \
   anyone with the link can view, and never edit it after selling, since every later buyer's copy \
   is made from it."

let package ~file ~slug ~name ~listing ~facts ~images (editions : W.edition list) downloads =
  let groups =
    List.map
      (fun (e : W.edition) ->
        ( Printf.sprintf "%s-%s.zip" slug e.key,
          List.filter_map
            (fun (d : download) -> if d.edition.key = e.key then Some d.name else None)
            downloads ))
      editions
  in
  let out, found =
    D.Shops.pack ~file
      {
        name = (if name = "" then "Spreadsheet" else name);
        source = "deliverables/spreadsheet";
        listing;
        files = List.map (fun (d : download) -> (d.name, d.bytes)) downloads;
        groups;
        images = List.map (fun (i : Pictures.image) -> (i.name, i.jpeg)) images;
        facts;
        external_links = [];
        notes =
          [
            ( "etsy",
              [
                "Downloads do not open in the Etsy app, which about half of Etsy's buyers use: \
                 each start guide says to download in a browser; say it in the description too.";
                masters;
              ] );
            ("gumroad", [ masters ]);
            ("payhip", [ masters ]);
            ("ko-fi", [ masters ]);
          ];
        decide =
          [
            "**Google Sheets masters.** Upload each .xlsx to Google Drive once, save it as a \
             Google Sheet, share it as anyone with the link can view and put its address into \
             deliverables.spreadsheet.sheets. Never edit a master after selling: buyers' copies \
             are made from it.";
          ];
      }
  in
  let at = Diagnostic.file file in
  let refused =
    List.map
      (fun (d : Diagnostic.t) -> Rule.report Spreadsheet_rules.channels ~at d.message ~fix:d.fix)
      found
    @ List.filter_map
        (fun (i : Pictures.image) ->
          if String.length i.jpeg <= Pictures.max_bytes then None
          else
            Some
              (Rule.report Spreadsheet_rules.channels ~at
                 (Printf.sprintf "The listing image %s is %s, over the 1 MB shops take." i.name
                    (D.Download.size (String.length i.jpeg)))
                 ~fix:"Report it to lfm with the workbook: its images are painted to fit."))
        images
  in
  (out, refused)

(* ── Tests ── *)

let%fixture editions =
  [
    { W.key = "en"; language = "en"; currency = "USD" };
    { W.key = "de"; language = "de"; currency = "EUR" };
  ]

let%fixture downloads ?(editions = editions) () =
  List.concat_map
    (fun (e : W.edition) ->
      [
        { name = "b-" ^ e.key ^ ".xlsx"; edition = e; kind = Blank; bytes = "PK" };
        { name = "b-" ^ e.key ^ "-example.xlsx"; edition = e; kind = Example; bytes = "PK" };
        { name = "b-" ^ e.key ^ "-start.pdf"; edition = e; kind = Start; bytes = "%PDF" };
      ])
    editions

let%fixture images n =
  List.init n (fun k -> { Pictures.name = Printf.sprintf "%02d.jpg" (k + 1); jpeg = "jpg" })

let%fixture has s sub = Text.contains s sub

let%test "the download page: a copy link per linked edition first, then each file with its note" =
  let p =
    page ~lang:"en" ~name:"Budget" ~version:"1.0"
      ~sheets:[ ("en", "https://docs.google.com/spreadsheets/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/edit") ]
      editions (downloads ())
  in
  let pos sub = Option.value (Text.find p sub) ~default:max_int in
  pos "Make my Google Sheets copy (EN)" < pos "b-en.xlsx"
  && (not (has p "(DE)</a>"))
  && has p "Excel EN example" && has p "Start guide DE (PDF)"
  && has p "The blank template for Excel"
  && has p "Version 1.0"

let%test
    "the shop package: a ZIP per edition once Etsy's five files do not hold them, each shop's \
     images up to its limit" =
  let out, refused =
    package ~file:"listing.md" ~slug:"b" ~name:"Budget" ~listing:None ~facts:[ "6 tabs" ]
      ~images:(images 12) editions (downloads ())
  in
  let names = List.map fst out in
  let etsy = List.assoc "stores/etsy.md" out
  and gumroad = List.assoc "stores/gumroad.md" out
  and payhip = List.assoc "stores/payhip.md" out in
  refused = [] && List.mem "b-en.zip" names && List.mem "b-de.zip" names
  && List.mem "b-de-start.pdf" names && has etsy "[`b-en.zip`]"
  && (not (has etsy "[`b-en.xlsx`]"))
  && has gumroad "[`b-en-start.pdf`]" && has gumroad "images/08.jpg"
  && (not (has gumroad "images/09.jpg"))
  && has payhip "images/04.jpg"
  && (not (has payhip "images/05.jpg"))
  && has etsy "images/12.jpg" && has etsy "Etsy app"
  && has etsy "anyone with the link can view"
  && has (List.assoc "README.md" out) "Google Sheets masters"
  &&
  let zip = List.assoc "b-en.zip" out in
  List.for_all (has zip) [ "b-en.xlsx"; "b-en-example.xlsx"; "b-en-start.pdf" ]
  && not (has zip "b-de")

let%test "one edition's three files go to Etsy as they are, without ZIPs" =
  let one = [ List.hd editions ] in
  let out, _ =
    package ~file:"listing.md" ~slug:"b" ~name:"Budget" ~listing:None ~facts:[] ~images:[] one
      (downloads ~editions:one ())
  in
  (not (List.mem_assoc "b-en.zip" out)) && has (List.assoc "stores/etsy.md" out) "[`b-en.xlsx`]"

let%test "a file or image a shop refuses is a spreadsheet.channels warning" =
  let big = String.make ((20 * 1024 * 1024) + 1) 'x' in
  let _, refused =
    package ~file:"listing.md" ~slug:"b" ~name:"Budget" ~listing:None ~facts:[]
      ~images:[ { Pictures.name = "01.jpg"; jpeg = String.make (Pictures.max_bytes + 1) 'j' } ]
      [ List.hd editions ]
      [ { name = "b-en.xlsx"; edition = List.hd editions; kind = Blank; bytes = big } ]
  in
  List.length refused = 2
  && List.for_all
       (fun (d : Diagnostic.t) ->
         Rule_id.to_string d.rule = "spreadsheet.channels" && d.severity = Severity.Warning)
       refused
