(* office.theme: a deck or a document set in what Word and PowerPoint start with looks like every
   other template a buyer has seen. Read from the theme lfm writes, so the check judges the file. *)
open Lfm_base

let theme =
  Rule.define "office.theme" ~severity:Severity.Warning
    ~help:
      "Warns when a deck's or a document's theme keeps a default Office theme: an accent, ink or \
       muted colour from the Office palettes (2007 to 2010, 2013 to 2022, 2023 and later), or \
       faces that are only Office's stock pair (Calibri with Cambria or Calibri Light, Aptos) or \
       only the system's standard sans and serif. A buyer opens it and sees every template Word \
       and PowerPoint start with. Choose the faces and the accent in the concept's Look from the \
       product's world and its research."
    "A deck's or document's theme is the product's own, not Office's default."

(* Each palette's accents, dark 2, light 2 and hyperlink, as Office writes them. *)
let palettes =
  [
    ( "Office 2007-2010",
      [ "4F81BD"; "C0504D"; "9BBB59"; "8064A2"; "4BACC6"; "F79646"; "1F497D"; "EEECE1"; "0000FF" ]
    );
    ( "Office 2013-2022",
      [ "5B9BD5"; "ED7D31"; "A5A5A5"; "FFC000"; "4472C4"; "70AD47"; "44546A"; "E7E6E6"; "0563C1" ]
    );
    ( "Office 2023+",
      [ "156082"; "E97132"; "196B24"; "0F9ED5"; "A02B93"; "4EA72E"; "0E2841"; "E8E8E8"; "467886" ]
    );
  ]

(* The face sets Office starts with: a theme whose faces all fall in one of them is Office's. *)
let stock_faces =
  [
    ("Calibri and Cambria", [ "calibri"; "calibri light"; "cambria" ]);
    ("Aptos", [ "aptos"; "aptos display"; "aptos narrow"; "aptos serif" ]);
    ("Arial and Times New Roman", [ "arial"; "times new roman" ]);
  ]

let first_family stack =
  let f = match String.index_opt stack ',' with Some i -> String.sub stack 0 i | None -> stack in
  let f = String.trim f in
  let n = String.length f in
  let f =
    if n >= 2 && (f.[0] = '"' || f.[0] = '\'') && f.[n - 1] = f.[0] then String.sub f 1 (n - 2)
    else f
  in
  String.lowercase_ascii f

let stock (t : Theme.t) ~at =
  let colours =
    List.filter_map
      (fun (role, c) ->
        let h = String.uppercase_ascii (Theme.hex c) in
        List.find_map
          (fun (palette, cs) ->
            if List.mem h cs then
              Some
                (Rule.report theme ~at
                   (Printf.sprintf "The %s %s is a colour of the %s theme." role c palette)
                   ~fix:
                     "Choose the accent in the concept's Look from the product's world: a colour \
                      its buyers' own things have, not the one Office starts with.")
            else None)
          palettes)
      [ ("accent", t.accent); ("ink", t.ink); ("muted colour", t.muted) ]
  in
  let faces =
    List.sort_uniq compare (List.filter (( <> ) "") (List.map first_family (Theme.families t)))
  in
  let face =
    if faces = [] then []
    else
      match
        List.find_opt (fun (_, set) -> List.for_all (fun f -> List.mem f set) faces) stock_faces
      with
      | Some (name, _) ->
          [
            Rule.report theme ~at
              (Printf.sprintf "The faces are only Office's %s." name)
              ~fix:
                "Set a text face and a heading face in the concept's Look chosen for this product \
                 (lfm embeds them, so buyers see them without installing anything).";
          ]
      | None -> []
  in
  colours @ face

(* ── Tests ── *)

let%fixture msgs t =
  List.map (fun (d : Diagnostic.t) -> d.message) (stock t ~at:(Diagnostic.file "concept.md"))

let%test "Office's palettes and stock faces are named; a set of the product's own is quiet" =
  let own = { Theme.base with text = "Lora"; heading = "Fraunces"; accent = "#7A2E2E" } in
  msgs own = []
  && msgs { own with accent = "#4472c4" }
     = [ "The accent #4472c4 is a colour of the Office 2013-2022 theme." ]
  && msgs { own with accent = "#156082" }
     = [ "The accent #156082 is a colour of the Office 2023+ theme." ]
  && msgs { own with text = "Calibri"; heading = "Cambria" }
     = [ "The faces are only Office's Calibri and Cambria." ]
  && msgs { own with text = "Aptos"; heading = "Aptos Display" }
     = [ "The faces are only Office's Aptos." ]
  && msgs { own with text = "Arial"; heading = "Arial" }
     = [ "The faces are only Office's Arial and Times New Roman." ]
  (* One stock face beside one of the product's own is a choice, not the default. *)
  && msgs { own with text = "Calibri"; heading = "Fraunces" } = []
  && msgs { own with text = "Lora"; heading = "Times New Roman" } = []
  (* No faces yet: deck.fonts and document.fonts ask for them. *)
  && msgs Theme.base = []
