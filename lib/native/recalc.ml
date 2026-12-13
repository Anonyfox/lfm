(* native/rust/src/recalc.rs. *)
open Engine

type value = Number of float | Text of string | Logical of bool | Error of string | Blank
type cell = { sheet : string; cell : string; value : value }

let value = function
  | `List [ `String "n"; `Float f ] -> Number f
  | `List [ `String "n"; `Int i ] -> Number (float_of_int i)
  | `List [ `String "s"; `String s ] -> Text s
  | `List [ `String "b"; `Bool b ] -> Logical b
  | `List [ `String "e"; `String e ] -> Error e
  | `List [ `String "blank" ] -> Blank
  | _ -> malformed "value"

let workbook v =
  match opt_str "error" v with
  | Some why -> Stdlib.Error why
  | None ->
      let sheets =
        Array.of_list
          (List.map (function `String s -> s | _ -> malformed "sheet") (list "sheets" v))
      in
      Ok
        (List.map
           (fun c ->
             let i = int "sheet" c in
             if i < 0 || i >= Array.length sheets then malformed "sheet index";
             { sheet = sheets.(i); cell = str "cell" c; value = value (req "value" c) })
           (list "cells" v))

let run ?(now = 0) workbooks =
  if workbooks = [] then Ok []
  else
    let w = Frame.writer ~size:(List.fold_left (fun n b -> n + String.length b) 0 workbooks) () in
    let request =
      Frame.encode w
        (`Assoc [ ("workbooks", `List (List.map (Frame.blob w) workbooks)); ("now", `Int now) ])
    in
    call "the recalculation engine (Formualizer)" recalc_run request (fun v _ ->
        let answers = list "workbooks" v in
        if List.length answers <> List.length workbooks then malformed "another number of workbooks";
        List.map workbook answers)

(* ── Tests: a workbook built here, part by part ── *)

let%fixture package dimension =
  let ns = "http://schemas.openxmlformats.org" in
  let xml body = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n" ^ body in
  let rels r =
    xml
      (Printf.sprintf "<Relationships xmlns=\"%s/package/2006/relationships\">%s</Relationships>" ns
         r)
  in
  Lfm_base.Zip.ordered
    [
      ( "[Content_Types].xml",
        xml
          (Printf.sprintf
             "<Types xmlns=\"%s/package/2006/content-types\"><Default Extension=\"rels\" \
              ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default \
              Extension=\"xml\" ContentType=\"application/xml\"/><Override \
              PartName=\"/xl/workbook.xml\" \
              ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override \
              PartName=\"/xl/worksheets/sheet1.xml\" \
              ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>"
             ns) );
      ( "_rels/.rels",
        rels
          (Printf.sprintf
             "<Relationship Id=\"rId1\" \
              Type=\"%s/officeDocument/2006/relationships/officeDocument\" \
              Target=\"xl/workbook.xml\"/>"
             ns) );
      ( "xl/workbook.xml",
        xml
          (Printf.sprintf
             "<workbook xmlns=\"%s/spreadsheetml/2006/main\" \
              xmlns:r=\"%s/officeDocument/2006/relationships\"><sheets><sheet name=\"Plan\" \
              sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>"
             ns ns) );
      ( "xl/_rels/workbook.xml.rels",
        rels
          (Printf.sprintf
             "<Relationship Id=\"rId1\" Type=\"%s/officeDocument/2006/relationships/worksheet\" \
              Target=\"worksheets/sheet1.xml\"/>"
             ns) );
      ( "xl/worksheets/sheet1.xml",
        xml
          (Printf.sprintf
             "<worksheet xmlns=\"%s/spreadsheetml/2006/main\"><dimension \
              ref=\"%s\"/><sheetData><row r=\"1\"><c r=\"A1\"><v>1.5</v></c><c \
              r=\"B1\"><f>A1*4</f><v>6</v></c><c r=\"C1\" t=\"str\"><f>\"total \
              \"&amp;B1</f><v>total 6</v></c></row><row r=\"2\"><c \
              r=\"A2\"><f>1/0</f><v>0</v></c><c r=\"B2\" t=\"b\"><f>B1=6</f><v>1</v></c><c \
              r=\"C2\"><f>TODAY()</f><v>0</v></c></row></sheetData></worksheet>"
             ns dimension) );
    ]

let%test "every formula cell recalculated from the bytes, TODAY at the caller's instant" =
  (* 2026-12-13T12:00:00Z is serial 46369. *)
  match run ~now:1_797_163_200 [ package "A1:C2"; package "A1:C2" ] with
  | Ok [ Ok cells; Ok again ] ->
      cells = again
      && List.map (fun c -> (c.sheet, c.cell, c.value)) cells
         = [
             ("Plan", "B1", Number 6.);
             ("Plan", "C1", Text "total 6");
             ("Plan", "A2", Error "#DIV/0!");
             ("Plan", "B2", Logical true);
             ("Plan", "C2", Number 46369.);
           ]
  | _ -> false

let%test "a dimension smaller than the cells is refused with Formualizer's message" =
  match run [ package "A1" ] with
  | Ok [ Stdlib.Error why ] -> Lfm_base.Text.contains why "dimension"
  | _ -> false

let%test "bytes that are no package are refused, not a failed call" =
  match run [ "not a zip" ] with Ok [ Stdlib.Error _ ] -> true | _ -> false
