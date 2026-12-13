open Lfm_base
module S = Lfm_office.Sfnt

let fault = "This is lfm's fault: report it with the document."
let rel_ns = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

(* ── Start tags, as a part's relationships and ids need them ── *)

let unescape s =
  if not (String.contains s '&') then s
  else
    let b = Buffer.create (String.length s) in
    let n = String.length s in
    let rec go i =
      if i >= n then ()
      else if s.[i] = '&' then (
        match String.index_from_opt s i ';' with
        | None ->
            Buffer.add_char b '&';
            go (i + 1)
        | Some j ->
            let e = String.sub s (i + 1) (j - i - 1) in
            (match e with
            | "amp" -> Buffer.add_char b '&'
            | "lt" -> Buffer.add_char b '<'
            | "gt" -> Buffer.add_char b '>'
            | "quot" -> Buffer.add_char b '"'
            | "apos" -> Buffer.add_char b '\''
            | _ -> (
                let code =
                  if String.length e > 1 && e.[0] = '#' then
                    if e.[1] = 'x' || e.[1] = 'X' then
                      int_of_string_opt ("0x" ^ String.sub e 2 (String.length e - 2))
                    else int_of_string_opt (String.sub e 1 (String.length e - 1))
                  else None
                in
                match code with
                | Some c when Uchar.is_valid c -> Buffer.add_utf_8_uchar b (Uchar.of_int c)
                | _ -> Buffer.add_string b ("&" ^ e ^ ";")));
            go (j + 1))
      else (
        Buffer.add_char b s.[i];
        go (i + 1))
    in
    go 0;
    Buffer.contents b

let is_name_char c =
  not (c = ' ' || c = '\t' || c = '\n' || c = '\r' || c = '/' || c = '>' || c = '=')

(* Every start tag (and empty-element tag) of a part: its name and attributes. The part has passed
   the schemas or is reported already, so the scan only needs to be safe, not strict. *)
let tags s =
  let n = String.length s in
  let out = ref [] in
  let skip_to i stop =
    match Text.find ~from:i s stop with Some j -> j + String.length stop | None -> n
  in
  let rec ws i = if i < n && Text.is_space s.[i] then ws (i + 1) else i in
  let rec name_end i = if i < n && is_name_char s.[i] then name_end (i + 1) else i in
  let rec attrs i acc =
    let i = ws i in
    if i >= n then (n, List.rev acc)
    else if s.[i] = '>' then (i + 1, List.rev acc)
    else if s.[i] = '/' then attrs (i + 1) acc
    else
      let e = name_end i in
      if e = i then (i + 1, List.rev acc)
      else
        let name = String.sub s i (e - i) in
        let j = ws e in
        if j < n && s.[j] = '=' then
          let k = ws (j + 1) in
          if k < n && (s.[k] = '"' || s.[k] = '\'') then
            match String.index_from_opt s (k + 1) s.[k] with
            | Some q -> attrs (q + 1) ((name, unescape (String.sub s (k + 1) (q - k - 1))) :: acc)
            | None -> (n, List.rev acc)
          else attrs k acc
        else attrs j ((name, "") :: acc)
  in
  let rec go i =
    match String.index_from_opt s i '<' with
    | None -> ()
    | Some i ->
        if Text.at s i "<!--" then go (skip_to i "-->")
        else if Text.at s i "<![CDATA[" then go (skip_to i "]]>")
        else if Text.at s i "<?" then go (skip_to i "?>")
        else if Text.at s i "<!" || Text.at s i "</" then go (skip_to i ">")
        else
          let e = name_end (i + 1) in
          let name = String.sub s (i + 1) (e - i - 1) in
          let next, a = attrs e [] in
          out := (name, a) :: !out;
          go next
  in
  go 0;
  List.rev !out

let local name =
  match String.index_opt name ':' with
  | Some i -> String.sub name (i + 1) (String.length name - i - 1)
  | None -> name

(* ── Paths ── *)

let normalise path =
  let rec go acc = function
    | [] -> List.rev acc
    | ("" | ".") :: rest -> go acc rest
    | ".." :: rest -> go (match acc with _ :: a -> a | [] -> []) rest
    | p :: rest -> go (p :: acc) rest
  in
  String.concat "/" (go [] (String.split_on_char '/' path))

(* The part a relationships part belongs to: word/_rels/document.xml.rels → word/document.xml;
   _rels/.rels → the package (""). *)
let source_of rels =
  let dir = Filename.dirname rels and base = Filename.basename rels in
  let owner = Filename.chop_suffix base ".rels" in
  let parent = Filename.dirname dir in
  if parent = "." then owner else parent ^ "/" ^ owner

let target ~source t =
  if String.starts_with ~prefix:"/" t then normalise t
  else
    let dir = Filename.dirname source in
    normalise (if source = "" || dir = "." then t else dir ^ "/" ^ t)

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

let check ~file bytes =
  let found = ref [] in
  let add msg = found := Rule.at Document_rules.package file msg ~fix:fault :: !found in
  (match Zip.read bytes with
  | Error why -> add (Printf.sprintf "The file is no ZIP archive Word opens: %s." why)
  | Ok entries -> (
      let names = Hashtbl.create 32 in
      List.iter
        (fun (h : Zip.header) ->
          if Hashtbl.mem names h.name then add (Printf.sprintf "%s is in the archive twice." h.name);
          Hashtbl.replace names h.name h;
          if h.made < 20 || h.needed < 20 then
            add
              (Printf.sprintf "%s: the ZIP entry carries version %d.%d; Word wants 2.0." h.name
                 (min h.made h.needed / 10)
                 (min h.made h.needed mod 10));
          if h.date = 0 then add (Printf.sprintf "%s: the ZIP entry has no date." h.name);
          if h.flags land 0x8 <> 0 then
            add (Printf.sprintf "%s: the ZIP entry is followed by a data descriptor." h.name))
        entries;
      let xml n = Filename.check_suffix n ".xml" || Filename.check_suffix n ".rels" in
      let parts =
        List.filter_map
          (fun (h : Zip.header) ->
            if not (xml h.name) then None
            else
              match Zip.contents h with
              | Ok d -> Some (h.name, d)
              | Error why ->
                  add (Printf.sprintf "%s cannot be read: %s." h.name why);
                  None)
          entries
      in
      (* Schemas. *)
      (match Lfm_native.Xsd.validate Docx parts with
      | Error why -> add (Printf.sprintf "The schema validation did not run: %s." why)
      | Ok outcomes ->
          List.iter
            (fun (part, o) ->
              match o with
              | Lfm_native.Xsd.Unchecked _ -> ()
              | Checked problems ->
                  List.iter
                    (fun (p : Lfm_native.problem) ->
                      add (Printf.sprintf "%s line %d: %s" part p.line (String.trim p.message)))
                    problems)
            outcomes);
      (* Content types. *)
      (match List.assoc_opt "[Content_Types].xml" parts with
      | None -> add "The package has no [Content_Types].xml."
      | Some ct ->
          let t = tags ct in
          let defaults =
            List.filter_map
              (fun (n, a) ->
                if local n = "Default" then
                  Option.map String.lowercase_ascii (List.assoc_opt "Extension" a)
                else None)
              t
          and overrides =
            List.filter_map
              (fun (n, a) -> if local n = "Override" then List.assoc_opt "PartName" a else None)
              t
          in
          List.iter
            (fun (h : Zip.header) ->
              let ext =
                String.lowercase_ascii
                  (match String.rindex_opt h.name '.' with
                  | Some i -> String.sub h.name (i + 1) (String.length h.name - i - 1)
                  | None -> "")
              in
              if
                h.name <> "[Content_Types].xml"
                && (not (List.mem ("/" ^ h.name) overrides))
                && not (List.mem ext defaults)
              then add (Printf.sprintf "%s has no content type." h.name))
            entries;
          List.iter
            (fun p ->
              if not (Hashtbl.mem names (normalise p)) then
                add
                  (Printf.sprintf "[Content_Types].xml names %s, which the package does not hold." p))
            overrides);
      (* Relationships: ids unique, targets present; then each part's ids resolving. *)
      let rels = Hashtbl.create 16 in
      List.iter
        (fun (name, d) ->
          if Filename.check_suffix name ".rels" then begin
            let source = source_of name in
            let ids = Hashtbl.create 16 in
            List.iter
              (fun (n, a) ->
                if local n = "Relationship" then begin
                  let id = Option.value (List.assoc_opt "Id" a) ~default:"" in
                  if Hashtbl.mem ids id then
                    add (Printf.sprintf "%s: the relationship id %s repeats." name id);
                  let t = Option.value (List.assoc_opt "Target" a) ~default:"" in
                  let outside = List.assoc_opt "TargetMode" a = Some "External" in
                  let resolved = target ~source t in
                  Hashtbl.replace ids id resolved;
                  if (not outside) && not (Hashtbl.mem names resolved) then
                    add
                      (Printf.sprintf
                         "%s: relationship %s points at %s, which the package does not hold." name
                         id t)
                end)
              (tags d);
            Hashtbl.replace rels source ids
          end)
        parts;
      List.iter
        (fun (name, d) ->
          if not (Filename.check_suffix name ".rels" || name = "[Content_Types].xml") then begin
            let t = tags d in
            let prefixes =
              List.concat_map
                (fun (_, a) ->
                  List.filter_map
                    (fun (k, v) ->
                      if v = rel_ns && String.starts_with ~prefix:"xmlns:" k then
                        Some (String.sub k 6 (String.length k - 6))
                      else None)
                    a)
                t
              |> List.sort_uniq compare
            in
            if prefixes <> [] then begin
              let ids = Hashtbl.find_opt rels name in
              List.iter
                (fun (_, a) ->
                  List.iter
                    (fun (k, v) ->
                      match String.index_opt k ':' with
                      | Some i when List.mem (String.sub k 0 i) prefixes ->
                          let known = match ids with Some h -> Hashtbl.mem h v | None -> false in
                          if not known then
                            add (Printf.sprintf "%s: %s=\"%s\" names no relationship." name k v)
                      | _ -> ())
                    a)
                t
            end
          end)
        parts;
      (* Embedded faces: each key must unlock its part. *)
      match List.assoc_opt "word/fontTable.xml" parts with
      | None -> ()
      | Some table ->
          let ids = Hashtbl.find_opt rels "word/fontTable.xml" in
          List.iter
            (fun (n, a) ->
              if String.starts_with ~prefix:"embed" (local n) then
                let id =
                  List.find_map
                    (fun (k, v) -> if local k = "id" && k <> "id" then Some v else None)
                    a
                in
                let key =
                  List.find_map (fun (k, v) -> if local k = "fontKey" then Some v else None) a
                in
                match (id, key, ids) with
                | Some id, Some key, Some ids -> (
                    match Option.bind (Hashtbl.find_opt ids id) (Hashtbl.find_opt names) with
                    | None -> () (* reported as a dangling id *)
                    | Some (h : Zip.header) ->
                        let head =
                          if h.meth = 8 then Zip.inflate ~limit:32 h.data
                          else Ok (String.sub h.data 0 (min 32 (String.length h.data)))
                        in
                        let ok =
                          match head with
                          | Ok d ->
                              let d = String.sub d 0 (min 32 (String.length d)) in
                              String.length d = 32 && sfnt_head (S.obfuscate ~key d)
                          | Error _ -> false
                        in
                        if not ok then
                          add
                            (Printf.sprintf "%s: the font key %s does not unlock %s."
                               "word/fontTable.xml" key h.name))
                | _, None, _ ->
                    add
                      (Printf.sprintf "word/fontTable.xml: %s embeds a face without a key."
                         (local n))
                | _ -> ())
            (tags table)));
  List.rev !found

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

(* The features document in the accent-headings look on A4, written twice from one embedding. *)
let%fixture written () =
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
  let src, _ = Source.read ~key:"everything" ~lang:"en" ~file:"en/everything.md" everything in
  let pictures = Hashtbl.create 1 in
  Hashtbl.replace pictures "images/pattern.png"
    { Lfm_office.Images.src = "images/pattern.png"; bytes = png; ext = "png"; px = 900; py = 300 };
  let embedded = Docx.embed fonts ~families:(Lfm_office.Theme.families theme) in
  let write () =
    Docx.write ~metrics ~embedded ~pictures ~product:"Feature Kit" ~seller:"Riverside Press" src
  in
  let a = write () in
  (a, write (), regular)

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
