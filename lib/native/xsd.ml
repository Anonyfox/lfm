(* native/rust/src/xsd.rs and xsd.c. *)
open Engine

type format = Xlsx | Docx | Pptx
type outcome = Checked of Engine.problem list | Unchecked of string

let attribution =
  "Office schemas: ECMA-376 5th edition (c) Ecma International, under its copyright licence; \
   Microsoft's Open Specifications extension schemas; xml.xsd (c) W3C, W3C Software and Document \
   License; XML schemas Copyright (c) 2011 DCMI, the Dublin Core Metadata Initiative \
   (https://dublincore.org/), CC BY 4.0 https://creativecommons.org/licenses/by/4.0/; with lfm's \
   fixes for Excel"

let format_name = function Xlsx -> "xlsx" | Docx -> "docx" | Pptx -> "pptx"

(* The answer is empty: a set that does not compile is reported by the validation that needs it. *)
let prepare format =
  ignore
    (call "the schema validator (libxml2)" xsd_prepare
       (Frame.encode (Frame.writer ()) (`Assoc [ ("format", `String (format_name format)) ]))
       (fun _ _ -> ()))

let validate format parts =
  if parts = [] then Ok []
  else
    let w = Frame.writer ~size:(List.fold_left (fun n (_, b) -> n + String.length b) 0 parts) () in
    let request =
      Frame.encode w
        (`Assoc
           [
             ("format", `String (format_name format));
             ("parts", `List (List.map (fun (_, b) -> Frame.blob w b) parts));
           ])
    in
    call "the schema validator (libxml2)" xsd_check request (fun v _ ->
        List.map
          (fun ((name, _), a) ->
            match (opt_str "error" a, opt_str "unchecked" a) with
            | Some why, _ -> malformed (name ^ ": " ^ why)
            | None, Some ns -> (name, Unchecked ns)
            | None, None ->
                ( name,
                  Checked
                    (List.map
                       (fun p ->
                         {
                           message = str "message" p;
                           file = name;
                           line = int "line" p;
                           column = int "column" p;
                         })
                       (list "problems" a)) ))
          (paired "parts" parts (list "parts" v)))

(* ── Tests ── *)

let%fixture sml body =
  "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" ^ body
  ^ "</worksheet>"

let%test
    "a minimal workbook's parts are valid, a foreign root is unchecked [budget 200ms: compiles the \
     xlsx schemas once]" =
  let rels =
    "<Relationships \
     xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship \
     Id=\"rId1\" \
     Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" \
     Target=\"xl/workbook.xml\"/></Relationships>"
  in
  match
    validate Xlsx
      [
        ("_rels/.rels", rels);
        ( "xl/worksheets/sheet1.xml",
          sml
            "<dimension ref=\"A1\"/><sheetData><row r=\"1\"><c \
             r=\"A1\"><v>1</v></c></row></sheetData>" );
        ("xl/drawings/vmlDrawing1.vml", "<xml xmlns:v=\"urn:schemas-microsoft-com:vml\"/>");
      ]
  with
  | Ok [ (_, Checked []); (_, Checked []); ("xl/drawings/vmlDrawing1.vml", Unchecked "") ] -> true
  | _ -> false

let%test "children out of schema order fail, naming the element, at its line and column" =
  match
    validate Xlsx
      [ ("xl/worksheets/sheet1.xml", sml "\n<sheetData/><cols><col min=\"1\" max=\"1\"/></cols>") ]
  with
  | Ok [ (_, Checked [ p ]) ] ->
      p.file = "xl/worksheets/sheet1.xml"
      && p.line = 2 && p.column = 13
      && Lfm_base.Text.contains p.message "cols': This element is not expected"
  | _ -> false

let%test "a font's properties out of Excel's order fail (Go lfm's repair trigger)" =
  let styles font =
    "<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><fonts \
     count=\"1\"><font>" ^ font ^ "</font></fonts></styleSheet>"
  in
  match
    validate Xlsx
      [
        ("xl/styles.xml", styles "<sz val=\"11\"/><b/><name val=\"Calibri\"/>");
        ("xl/styles.xml", styles "<b/><sz val=\"11\"/><name val=\"Calibri\"/>");
      ]
  with
  | Ok [ (_, Checked [ p ]); (_, Checked []) ] ->
      Lfm_base.Text.contains p.message "}b': This element is not expected"
  | _ -> false

let%test "broken XML is a problem of its part" =
  match validate Docx [ ("word/document.xml", "<w:document") ] with
  | Ok [ (_, Checked (_ :: _)) ] -> true
  | _ -> false
