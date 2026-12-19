open Lfm_base
module S = Lfm_office.Sfnt

let fault = "This is lfm's fault: report it with the document."

(* ── Fonts ── *)

(* An sfnt's first bytes: its version, a table count and the binary-search fields that follow from
   it. Sixteen bytes that a wrong key turns to noise. *)
let sfnt_head s =
  String.length s >= 12
  && (let v = String.sub s 0 4 in
      v = "\x00\x01\x00\x00" || v = "OTTO" || v = "true")
  &&
  let tables = String.get_uint16_be s 4 in
  tables >= 1 && tables <= 255
  &&
  let rec pow p = if p * 2 <= tables then pow (p * 2) else p in
  String.get_uint16_be s 6 = 16 * pow 1

(* ── The check ── *)

module P = Lfm_office.Package_check

(* Embedded faces: each key must unlock its part. *)
let font_keys (p : P.package) add =
  match P.part p "word/fontTable.xml" with
  | None -> ()
  | Some table ->
      List.iter
        (fun (n, a) ->
          if String.starts_with ~prefix:"embed" (P.local n) then
            let id =
              List.find_map (fun (k, v) -> if P.local k = "id" && k <> "id" then Some v else None) a
            in
            let key =
              List.find_map (fun (k, v) -> if P.local k = "fontKey" then Some v else None) a
            in
            match (id, key) with
            | Some id, Some key -> (
                match
                  Option.bind (P.relationship p ~source:"word/fontTable.xml" id) (fun (t, _) ->
                      Hashtbl.find_opt p.names t)
                with
                | None -> () (* reported as a dangling id *)
                | Some (h : Zip.header) ->
                    let ok =
                      match P.head h 32 with
                      | Some d -> String.length d = 32 && sfnt_head (S.obfuscate ~key d)
                      | None -> false
                    in
                    if not ok then
                      add
                        (Printf.sprintf "%s: the font key %s does not unlock %s."
                           "word/fontTable.xml" key h.name))
            | _, None ->
                add
                  (Printf.sprintf "word/fontTable.xml: %s embeds a face without a key." (P.local n))
            | _ -> ())
        (P.tags table)

let check ~file bytes =
  P.check ~format:Docx ~app:"Word" ~rule:Document_rules.package ~fix:fault ~more:font_keys ~file
    bytes

(* ── Tests ── *)

let%fixture everything =
  {|---
title: Everything Proof
cover: true
header: Feature Proof · ==Riverside Press==
footer: Page {page} of {pages}
---
::: title
Everything in one document
A subtitle line under the title
:::

A paragraph with **bold**, *italic*, ***both***, a [link to the site](https://example.org) and a field ==Margaret Ellison== to replace.
A second line of the same paragraph, after a line break.

A second paragraph, so indent themes indent it, with quotes "like these", 'single ones', a dash -- and an ellipsis... 12 kg, 75 € and § 14.

# Heading one

## Heading two

### Heading three

- First bullet
  - Second level
    - Third level
- Back to the first level

1. First step
   1. A sub step
   2. Another sub step
2. Second step

- [ ] An open task
- [x] A done task

| Left | Center | Right | Auto |
| :-- | :-: | --: | --- |
| Apples | 3 | 1.20 | 3.60 |
| Pears | 2 | 0.80 | 1.60 |
| **Total** | | | **5.20** |

![A test pattern](images/pattern.png "60%")

![A small mark](images/pattern.png "25mm")

---

> ### A note
>
> A box with a note for the buyer.
>
> - one item
> - another item

* * *

::: columns 1 2 1
**Left**
A narrow column.
+++
**Middle**
| Item | Qty |
| --- | --- |
| Seeds | 4 |
+++
**Right**
==Fill me==
:::

::: form
Name: ==Daniel Okafor==
Date:
Notes: A long value that runs over the width of the field to show how a form row wraps onto a second line.
:::

::: signature
Buyer
Seller
Witness
:::
|}

let%fixture lora () =
  let faces =
    List.map
      (fun n ->
        let bytes = Option.get (Fs.read ("../book/data/fonts/" ^ n ^ ".bin")) in
        { Lfm_office.Fonts.file = n ^ ".ttf"; bytes; face = Result.get_ok (S.read bytes) })
      [ "Lora-Regular"; "Lora-Bold"; "Lora-Italic"; "Lora-BoldItalic" ]
  in
  { Lfm_office.Fonts.faces; licences = [] }

let%fixture png =
  "\x89PNG\r\n\
   \x1a\n\
   \x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00\x1f\x15\xc4\x89\x00\x00\x00\x00IEND\xaeB`\x82"

(* A writer for any document in the accent-headings look on A4, its faces embedded once. *)
let%fixture writer () =
  let fonts = lora () in
  let theme =
    Lfm_office.Theme.resolve
      {
        Lfm_office.Theme.empty_look with
        text_font = "Lora";
        headings = "regular";
        heading_color = "accent";
        text_size = 11.;
        line_height = 1.45;
        glyph = "\u{2766}";
        accent_color = "#9C4A2C";
      }
  in
  let regular = Lfm_office.Fonts.regular fonts "Lora" in
  let metrics = Lfm_office.Theme.layout theme Lfm_office.Paper.a4 ~text:regular ~heading:regular in
  let pictures = Hashtbl.create 1 in
  Hashtbl.replace pictures "images/pattern.png"
    { Lfm_office.Images.src = "images/pattern.png"; bytes = png; ext = "png"; px = 900; py = 300 };
  let embedded = Docx.embed fonts ~families:(Lfm_office.Theme.families theme) in
  let write ~key text =
    let src, _ = Source.read ~key ~lang:"en" ~file:("en/" ^ key ^ ".md") text in
    Docx.write ~metrics ~embedded ~pictures ~product:"Feature Kit" ~seller:"Riverside Press" src
  in
  (write, regular)

(* The features document, written twice from one embedding. *)
let%fixture written () =
  let write, regular = writer () in
  (write ~key:"everything" everything, write ~key:"everything" everything, regular)

let%fixture part docx name =
  match Zip.read docx with
  | Ok hs -> Result.get_ok (Zip.contents (List.find (fun (h : Zip.header) -> h.name = name) hs))
  | Error e -> failwith e

let%fixture repack docx edit =
  match Zip.read docx with
  | Ok hs ->
      Zip.pack ~date:(2026, 1, 1)
        (List.map
           (fun (h : Zip.header) -> Zip.File (h.name, edit h.name (Result.get_ok (Zip.contents h))))
           hs)
  | Error e -> failwith e

let%test
    "every construct of the features document writes a package Word opens: schemas, types, \
     relationships, font keys [budget 400ms: the docx schemas compiled once, Lora deflated]" =
  let docx, _, _ = written () in
  check ~file:"Everything Proof.docx" docx = []

let%test "the same document is the same bytes" =
  let a, b, _ = written () in
  a = b

let%test "the key fragments: head row, total rule, embedded face, fields, cover, tint, theme links"
    =
  let docx, _, regular = written () in
  let doc = part docx "word/document.xml" and table = part docx "word/fontTable.xml" in
  let has = Text.contains in
  let key = S.font_key "Lora" in
  has doc "<w:trPr><w:cantSplit/><w:tblHeader/></w:trPr>"
  (* The total row: a rule above every cell. *)
  && has doc
       {|<w:tcBorders><w:top w:val="single" w:sz="6" w:space="0" w:color="1E1F22" w:themeColor="text1"/></w:tcBorders>|}
  && has table (Printf.sprintf {|<w:embedRegular r:id="rIdF1" w:fontKey="%s"/>|} key)
  && has table {|<w:embedBoldItalic r:id="rIdF4"|}
  && has (part docx "word/footer1.xml")
       "<w:instrText xml:space=\"preserve\"> NUMPAGES </w:instrText>"
  && has (part docx "word/header1.xml")
       {|<w:highlight w:val="yellow"/></w:rPr><w:t xml:space="preserve">Riverside Press</w:t>|}
  && has doc "<w:titlePg/></w:sectPr>"
  && has doc {|w:themeFill="accent1" w:themeFillTint="1A"|}
  (* A heading in a box is a Quote paragraph. *)
  && has doc {|<w:pStyle w:val="Quote"/></w:pPr><w:r><w:t xml:space="preserve">A note</w:t>|}
  && has doc {|<w:jc w:val="right"/>|}
  && has doc {|<w:jc w:val="center"/>|}
  && has (part docx "word/settings.xml") "<w:embedTrueTypeFonts/>"
  (* The ornament: the glyph where Lora draws it, else the short rule. *)
  && (if S.covers (Option.get regular) (Uchar.of_int 0x2766) then has doc "<w:t>\u{2766}</w:t>"
      else has doc {|<w:pStyle w:val="Ornament"/><w:pBdr>|})
  (* Checkboxes in Arial unless Lora draws both boxes. *)
  && has (part docx "word/numbering.xml")
       (if S.covers (Option.get regular) (Uchar.of_int 0x2610) then {|w:ascii="Lora"|}
        else
          {|<w:lvlText w:val="□"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="283" w:hanging="283"/></w:pPr><w:rPr><w:rFonts w:ascii="Arial"|})
  && has (part docx "word/styles.xml")
       {|<w:style w:type="paragraph" w:styleId="Quote"><w:name w:val="Quote"/><w:basedOn w:val="Normal"/><w:qFormat/>|}
  && not
       (has (part docx "word/styles.xml")
          {|<w:name w:val="Spacer"/><w:basedOn w:val="Normal"/><w:qFormat/>|})

let%test "no accent: ink is text1, never accent1" =
  let fonts = lora () in
  let theme = Lfm_office.Theme.resolve { Lfm_office.Theme.empty_look with text_font = "Lora" } in
  let metrics = Lfm_office.Theme.layout theme Lfm_office.Paper.letter ~text:None ~heading:None in
  let src, _ = Source.read ~key:"x" ~lang:"de" ~file:"x.md" "---\ntitle: X\n---\n# Hallo\n" in
  let docx =
    Docx.write ~metrics ~embedded:(Docx.embed fonts ~families:[]) ~pictures:(Hashtbl.create 1)
      ~product:"P" ~seller:"S" src
  in
  let styles = part docx "word/styles.xml" in
  check ~file:"x.docx" docx = []
  && Text.contains styles {|w:val="1E1F22" w:themeColor="text1"|}
  && (not (Text.contains styles "accent1"))
  && Text.contains (part docx "word/settings.xml")
       {|<w:decimalSymbol w:val=","/><w:listSeparator w:val=";"/>|}

let%test "an embedded face is the original once its key is applied again" =
  let docx, _, _ = written () in
  let font = part docx "word/fonts/font1.odttf" in
  let lora = (List.hd (lora ()).faces).bytes in
  font <> lora && S.obfuscate ~key:(S.font_key "Lora") font = lora

let%test
    "a part out of schema order, a dangling id, a wrong key and an undated entry are each reported \
     [budget 300ms: the schemas]" =
  let docx, _, _ = written () in
  let broken =
    repack docx (fun name d ->
        match name with
        | "word/document.xml" ->
            Text.replace_all d ~sub:"<w:body>"
              ~by:
                {|<w:body><w:p><w:pPr><w:jc w:val="center"/><w:pStyle w:val="Normal"/></w:pPr><w:hyperlink r:id="rId99"/></w:p>|}
        | "word/fontTable.xml" ->
            Text.replace_all d ~sub:(S.font_key "Lora") ~by:"{00000000-0000-0000-0000-000000000000}"
        | _ -> d)
  in
  (* Entry 0's local date cleared. *)
  let broken = Bytes.of_string broken in
  Bytes.set_uint16_le broken 12 0;
  let found =
    List.map (fun (d : Diagnostic.t) -> d.message) (check ~file:"b.docx" (Bytes.to_string broken))
  in
  let any s = List.exists (fun m -> Text.contains m s) found in
  any "word/document.xml line" && any "pStyle"
  && any {|r:id="rId99" names no relationship|}
  && any "does not unlock word/fonts/font1.odttf"
  && any "[Content_Types].xml: the ZIP entry has no date."

let%test "a number column's cells take the tabular style, text columns the plain one" =
  let a, _, _ = written () in
  let body = part a "word/document.xml" and styles = part a "word/styles.xml" in
  let style id =
    match Text.find styles (Printf.sprintf {|w:styleId="%s"|} id) with
    | Some k ->
        let e =
          Option.value (Text.find ~from:k styles "</w:style>") ~default:(String.length styles)
        in
        String.sub styles k (e - k)
    | None -> ""
  in
  Text.contains body {|w:val="TableFigures"|}
  && Text.contains body {|w:val="TableText"|}
  && Text.contains (style "TableFigures") "numSpacing"
  && not (Text.contains (style "TableText") "numSpacing")

(* ── An independent reader ── *)

(* rdocx (test/docx), a .docx library that shares no code with lfm, reads each package: its body's
   text, or why it refuses the package. One process for a whole test, the paths streamed in. *)
let%fixture rdocx docs =
  Lfm_testkit.with_temp_dir "lfm-rdocx" @@ fun dir ->
  let paths =
    List.mapi
      (fun k docx ->
        let path = Filename.concat dir (Printf.sprintf "%d.docx" k) in
        Fs.write_atomic path docx;
        path)
      docs
  in
  List.map
    (fun line ->
      match Json.of_string line with
      | Ok (`Assoc [ ("text", `String text) ]) -> Ok text
      | Ok (`Assoc [ ("error", `String e) ]) -> Error e
      | _ -> failwith "malformed rdocx answer")
    (Lfm_testkit.oracle "../../test/docx/rdocx" paths)

(* The words lfm wrote in the body: each paragraph's text runs joined, paragraphs, line breaks and
   tabs apart. *)
let%fixture written_words docx =
  let p =
    List.fold_left
      (fun p sub -> Text.replace_all p ~sub ~by:("<w:t> </w:t>" ^ sub))
      (part docx "word/document.xml") [ "</w:p>"; "<w:br"; "<w:tab" ]
  in
  let b = Buffer.create 4096 in
  let rec go i =
    match Text.find ~from:i p "<w:t" with
    | None -> ()
    | Some s -> (
        match String.index_from_opt p s '>' with
        | Some gt when p.[gt - 1] <> '/' && (p.[s + 4] = '>' || p.[s + 4] = ' ') -> (
            match Text.find ~from:gt p "</w:t>" with
            | Some e ->
                Buffer.add_string b (Lfm_html.Html.unescape (String.sub p (gt + 1) (e - gt - 1)));
                go e
            | None -> ())
        | Some gt -> go gt
        | None -> ())
  in
  go 0;
  Text.words (Buffer.contents b)

let%fixture agrees docx answer =
  match answer with Ok text -> Text.words text = written_words docx | Error _ -> false

let%test
    "rdocx, an independent reader, opens the features documents and reads the words lfm wrote \
     [budget 400ms: the rdocx oracle started, two documents written]" =
  let write, _ = writer () in
  let ceremony = Option.get (Fs.read "testdata/features/en/ceremony.md") in
  let docs = [ write ~key:"everything" everything; write ~key:"ceremony" ceremony ] in
  (* A body cut in half is refused: the reader is a check, not an echo. *)
  let cut =
    repack (List.hd docs) (fun name x ->
        if name = "word/document.xml" then String.sub x 0 (String.length x / 2) else x)
  in
  match rdocx (cut :: docs) with
  | Error _ :: answers -> List.for_all2 agrees docs answers
  | _ -> false

(* Random documents: every block and inline the format has, nested where it nests, with words that
   need escaping, other scripts, combining marks and emoji. *)
let%fixture random_document rng =
  let pick l = List.nth l (Random.State.int rng (List.length l)) in
  let word () =
    pick
      [
        "plot";
        "fee";
        "Ä";
        "naïve";
        "e\u{0301}";
        "日本語";
        "عربي";
        "😀";
        "a&b";
        "<tag>";
        "\"q\"";
        "it's";
        "x]]>y";
        "&amp;";
        "75\u{a0}€";
        "§";
        "--";
        "...";
        "{page}";
        "Tab\tbed";
        "12.50";
      ]
  in
  let words n = String.concat " " (List.init (1 + Random.State.int rng n) (fun _ -> word ())) in
  let inline () =
    match Random.State.int rng 6 with
    | 0 -> "**" ^ words 3 ^ "**"
    | 1 -> "*" ^ words 3 ^ "*"
    | 2 -> "==" ^ words 2 ^ "=="
    | 3 -> "[" ^ words 2 ^ "](https://example.org/" ^ string_of_int (Random.State.int rng 9) ^ ")"
    | _ -> words 6
  in
  let line () = String.concat " " (List.init (1 + Random.State.int rng 4) (fun _ -> inline ())) in
  let rec block depth =
    match Random.State.int rng (if depth > 0 then 9 else 14) with
    | 0 -> String.make (1 + Random.State.int rng 3) '#' ^ " " ^ words 4
    | 1 -> "- " ^ line () ^ "\n  - " ^ line () ^ "\n- " ^ line ()
    | 2 -> "1. " ^ line () ^ "\n   1. " ^ line () ^ "\n2. " ^ line ()
    | 3 -> "- [ ] " ^ line () ^ "\n- [x] " ^ line ()
    | 4 ->
        let cells () = "| " ^ words 2 ^ " | " ^ words 2 ^ " | " ^ words 1 ^ " |" in
        String.concat "\n" [ cells (); "| :-- | :-: | --: |"; cells (); cells () ]
    | 5 -> "> " ^ line () ^ "\n>\n> " ^ line ()
    | 6 -> "* * *"
    | 7 -> "![" ^ words 2 ^ "](images/pattern.png \"40%\")"
    | 8 -> line () ^ "\n" ^ line ()
    | 9 -> "::: center\n" ^ line () ^ "\n:::"
    | 10 -> "::: columns 1 1\n" ^ block (depth + 1) ^ "\n+++\n" ^ block (depth + 1) ^ "\n:::"
    | 11 -> "::: form\n" ^ words 1 ^ ": ==" ^ words 2 ^ "==\n" ^ words 1 ^ ":\n:::"
    | 12 -> "::: signature\n" ^ words 1 ^ "\n" ^ words 1 ^ "\n:::"
    | _ -> "---"
  in
  let blocks = List.init (2 + Random.State.int rng 10) (fun _ -> block 0) in
  "---\ntitle: " ^ words 3 ^ "\n---\n::: title\n" ^ words 4 ^ "\n:::\n\n"
  ^ String.concat "\n\n" blocks

let%test
    "any document the writer makes, rdocx opens, reading the words lfm wrote [budget 1500ms: 40 \
     random documents written and read]" =
  let write, _ = writer () in
  let rng = Random.State.make [| 0xd0c5 |] in
  let docs =
    List.init 40 (fun k -> write ~key:(Printf.sprintf "random-%d" k) (random_document rng))
  in
  let answers = rdocx docs in
  List.for_all2 agrees docs answers
  && List.for_all
       (function Ok text -> List.length (Text.words text) >= 10 | Error _ -> false)
       answers
