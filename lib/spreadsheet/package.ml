open Lfm_base

(* ── Schema order (ECMA-376 transitional): the sequence of children each element allows ── *)

let worksheet_order =
  [ "sheetPr"; "dimension"; "sheetViews"; "sheetFormatPr"; "cols"; "sheetData"; "sheetCalcPr";
    "sheetProtection"; "protectedRanges"; "scenarios"; "autoFilter"; "sortState"; "dataConsolidate";
    "customSheetViews"; "mergeCells"; "phoneticPr"; "conditionalFormatting"; "dataValidations";
    "hyperlinks"; "printOptions"; "pageMargins"; "pageSetup"; "headerFooter"; "rowBreaks"; "colBreaks";
    "customProperties"; "cellWatches"; "ignoredErrors"; "smartTags"; "drawing"; "legacyDrawing";
    "legacyDrawingHF"; "picture"; "oleObjects"; "controls"; "webPublishItems"; "tableParts"; "extLst" ]
[@@ocamlformat "disable"]

let orders =
  [
    ("worksheet", worksheet_order);
    ( "workbook",
      [ "fileVersion"; "fileSharing"; "workbookPr"; "workbookProtection"; "bookViews"; "sheets";
        "functionGroups"; "externalReferences"; "definedNames"; "calcPr"; "oleSize";
        "customWorkbookViews"; "pivotCaches"; "smartTagPr"; "smartTagTypes"; "webPublishing";
        "fileRecoveryPr"; "webPublishObjects"; "extLst" ] );
    ( "styleSheet",
      [ "numFmts"; "fonts"; "fills"; "borders"; "cellStyleXfs"; "cellXfs"; "cellStyles"; "dxfs";
        "tableStyles"; "colors"; "extLst" ] );
    ( "font",
      [ "b"; "i"; "strike"; "condense"; "extend"; "outline"; "shadow"; "u"; "vertAlign"; "sz";
        "color"; "name"; "family"; "charset"; "scheme" ] );
    ("border", [ "left"; "right"; "top"; "bottom"; "diagonal"; "vertical"; "horizontal" ]);
    ("xf", [ "alignment"; "protection"; "extLst" ]);
    ("dxf", [ "font"; "numFmt"; "fill"; "alignment"; "border"; "protection"; "extLst" ]);
    ("sheetView", [ "pane"; "selection"; "pivotSelection"; "extLst" ]);
    ("dataValidation", [ "formula1"; "formula2" ]);
    ( "chartSpace",
      [ "date1904"; "lang"; "roundedCorners"; "AlternateContent"; "style"; "clrMapOvr";
        "pivotSource"; "protection"; "chart"; "spPr"; "txPr"; "externalData"; "printSettings";
        "userShapes"; "extLst" ] );
    ( "chart",
      [ "title"; "autoTitleDeleted"; "pivotFmts"; "view3D"; "floor"; "sideWall"; "backWall";
        "plotArea"; "legend"; "plotVisOnly"; "dispBlanksAs"; "showDLblsOverMax"; "extLst" ] );
    ("pieChart", [ "varyColors"; "ser"; "dLbls"; "firstSliceAng"; "extLst" ]);
    ("doughnutChart", [ "varyColors"; "ser"; "dLbls"; "firstSliceAng"; "holeSize"; "extLst" ]);
    ( "barChart",
      [ "barDir"; "grouping"; "varyColors"; "ser"; "dLbls"; "gapWidth"; "overlap"; "serLines";
        "axId"; "extLst" ] );
    ( "lineChart",
      [ "grouping"; "varyColors"; "ser"; "dLbls"; "dropLines"; "hiLowLines"; "upDownBars"; "marker";
        "smooth"; "axId"; "extLst" ] );
    ( "catAx",
      [ "axId"; "scaling"; "delete"; "axPos"; "majorGridlines"; "minorGridlines"; "title"; "numFmt";
        "majorTickMark"; "minorTickMark"; "tickLblPos"; "spPr"; "txPr"; "crossAx"; "crosses";
        "crossesAt"; "auto"; "lblAlgn"; "lblOffset"; "tickLblSkip"; "tickMarkSkip"; "noMultiLvlLbl";
        "extLst" ] );
    ( "valAx",
      [ "axId"; "scaling"; "delete"; "axPos"; "majorGridlines"; "minorGridlines"; "title"; "numFmt";
        "majorTickMark"; "minorTickMark"; "tickLblPos"; "spPr"; "txPr"; "crossAx"; "crosses";
        "crossesAt"; "crossBetween"; "majorUnit"; "minorUnit"; "dispUnits"; "extLst" ] );
    ("legend", [ "legendPos"; "legendEntry"; "layout"; "overlay"; "spPr"; "txPr"; "extLst" ]);
    ("title", [ "tx"; "layout"; "overlay"; "spPr"; "txPr"; "extLst" ]);
  ]
[@@ocamlformat "disable"]

(* A series' children depend on its chart (CT_PieSer, CT_BarSer, CT_LineSer). *)
let series_order = function
  | "pieChart" | "doughnutChart" ->
      Some [ "idx"; "order"; "tx"; "spPr"; "explosion"; "dPt"; "dLbls"; "cat"; "val"; "extLst" ]
  | "barChart" ->
      Some
        [ "idx"; "order"; "tx"; "spPr"; "invertIfNegative"; "pictureOptions"; "dPt"; "dLbls";
          "trendline"; "errBars"; "cat"; "val"; "shape"; "extLst" ]
  | "lineChart" ->
      Some
        [ "idx"; "order"; "tx"; "spPr"; "marker"; "dPt"; "dLbls"; "trendline"; "errBars"; "cat";
          "val"; "smooth"; "extLst" ]
  | _ -> None
[@@ocamlformat "disable"]

let order_problems part (root : Xml.element) =
  let out = ref [] in
  let check (e : Xml.element) order =
    let rank = Hashtbl.create 32 in
    List.iteri (fun i n -> Hashtbl.replace rank n i) order;
    ignore
      (List.fold_left
         (fun last (c : Xml.element) ->
           let n = Xml.local c.name in
           match Hashtbl.find_opt rank n with
           | None ->
               out :=
                 Printf.sprintf "%s: <%s> holds <%s>, which its schema does not allow." part
                   (Xml.local e.name) n
                 :: !out;
               last
           | Some r ->
               if r < last then
                 out :=
                   Printf.sprintf "%s: <%s> comes after what follows it in <%s>'s schema order."
                     part n (Xml.local e.name)
                   :: !out;
               Int.max r last)
         (-1) (Xml.elements e))
  in
  let rec walk parent (e : Xml.element) =
    let n = Xml.local e.name in
    (* sheetData and the cells are checked on their own; skip their thousands of rows here. *)
    if n <> "sheetData" then begin
      (match List.assoc_opt n orders with
      | Some o when not (n = "title" && parent = "valAx") -> check e o
      | _ -> ());
      (if n = "ser" then match series_order parent with Some o -> check e o | None -> ());
      List.iter (walk n) (Xml.elements e)
    end
  in
  walk "" root;
  List.rev !out

(* ── References in A1 notation ── *)

let cell_of s =
  let n = String.length s in
  let i = ref 0 in
  while !i < n && s.[!i] >= 'A' && s.[!i] <= 'Z' do
    incr i
  done;
  if !i = 0 || !i = n || !i > 3 then None
  else
    match int_of_string_opt (String.sub s !i (n - !i)) with
    | Some r when r >= 1 && r <= Ast.max_rows && s.[!i] <> '0' ->
        let c = Ast.column_number (String.sub s 0 !i) in
        if c <= Ast.max_cols then Some (c, r) else None
    | _ -> None

(* The sheet names a formula or a defined name refers to: ['My sheet'!…] and [Log!…], outside
   text in double quotes. *)
let sheets_named text =
  let n = String.length text in
  let out = ref [] in
  let i = ref 0 in
  while !i < n do
    match text.[!i] with
    | '"' ->
        incr i;
        while !i < n && not (text.[!i] = '"' && not (!i + 1 < n && text.[!i + 1] = '"')) do
          if text.[!i] = '"' then i := !i + 2 else incr i
        done;
        incr i
    | '\'' ->
        let b = Buffer.create 16 in
        incr i;
        let closed = ref false in
        while !i < n && not !closed do
          if text.[!i] = '\'' then
            if !i + 1 < n && text.[!i + 1] = '\'' then (
              Buffer.add_char b '\'';
              i := !i + 2)
            else (
              closed := true;
              incr i)
          else (
            Buffer.add_char b text.[!i];
            incr i)
        done;
        if !i < n && text.[!i] = '!' then out := Buffer.contents b :: !out
    | c when c = '_' || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || Char.code c >= 0x80 ->
        let start = !i in
        while
          !i < n
          &&
          match text.[!i] with
          | 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' | '.' -> true
          | c -> Char.code c >= 0x80
        do
          incr i
        done;
        if !i < n && text.[!i] = '!' then out := String.sub text start (!i - start) :: !out
    | _ -> incr i
  done;
  List.rev !out

(* A newer function named without its _xlfn. prefix, outside text: Excel shows #NAME?. One pass
   over the formula, every name followed by "(" looked up; thousands of formulas a file. *)
let prefixed = List.filter (fun f -> Fn.prefix f <> "") Fn.all
let prefixed_names = List.map Fn.name prefixed
let ident = function 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' | '.' -> true | _ -> false
let has name names = List.exists (String.equal name) names

let unprefixed text =
  let n = String.length text in
  let found = ref [] in
  let quoted = ref false in
  let i = ref 0 in
  while !i < n do
    let c = String.unsafe_get text !i in
    if c = '"' then (
      quoted := not !quoted;
      incr i)
    else if !quoted || not (ident c) then incr i
    else
      let start = !i in
      while !i < n && ident (String.unsafe_get text !i) do
        incr i
      done;
      if !i < n && text.[!i] = '(' then
        let name = String.uppercase_ascii (String.sub text start (!i - start)) in
        if has name prefixed_names && not (has name !found) then found := name :: !found
  done;
  List.filter (fun f -> has f !found) prefixed_names

let bad_sheet_char c = String.contains ":\\/?*[]" c

let check parts =
  let out = ref [] in
  let bad fmt = Printf.ksprintf (fun m -> out := m :: !out) fmt in
  let bytes = Hashtbl.create 32 in
  List.iter (fun (n, b) -> Hashtbl.replace bytes n b) parts;
  let xml = Hashtbl.create 32 in
  List.iter
    (fun (name, body) ->
      if List.exists (Filename.check_suffix name) [ ".xml"; ".rels"; ".vml" ] then
        match Xml.read body with
        | Ok root -> Hashtbl.replace xml name root
        | Error why -> bad "%s is not well-formed XML: %s." name why)
    parts;
  let part name = Hashtbl.find_opt xml name in
  (* ── Content types ── *)
  (match part "[Content_Types].xml" with
  | None -> bad "The package has no [Content_Types].xml."
  | Some types ->
      let defaults =
        List.filter_map
          (fun e -> Option.map String.lowercase_ascii (Xml.attr e "Extension"))
          (Xml.find_all types "Default")
      in
      let overrides =
        List.filter_map (fun e -> Xml.attr e "PartName") (Xml.find_all types "Override")
      in
      List.iter
        (fun o ->
          let name =
            if String.starts_with ~prefix:"/" o then String.sub o 1 (String.length o - 1) else o
          in
          if not (Hashtbl.mem bytes name) then
            bad "[Content_Types].xml names %s, which the package lacks." o)
        overrides;
      List.iter
        (fun (name, _) ->
          if name <> "[Content_Types].xml" then
            let base = Filename.basename name in
            let ext =
              match String.rindex_opt base '.' with
              | Some i ->
                  String.lowercase_ascii (String.sub base (i + 1) (String.length base - i - 1))
              | None -> ""
            in
            if not (List.mem ("/" ^ name) overrides || List.mem ext defaults) then
              bad "%s has no content type." name)
        parts);
  (* ── Relationships, and every part reached from the root ── *)
  let source_of rels =
    (* xl/_rels/workbook.xml.rels belongs to xl/workbook.xml; _rels/.rels to the package. *)
    let dir = Filename.dirname (Filename.dirname rels) in
    let base = Filename.chop_suffix (Filename.basename rels) ".rels" in
    if base = "" then "" else if dir = "." then base else dir ^ "/" ^ base
  in
  let resolve source target =
    if String.starts_with ~prefix:"/" target then String.sub target 1 (String.length target - 1)
    else
      let dir = match Filename.dirname source with "." -> [] | d -> String.split_on_char '/' d in
      let segs =
        List.fold_left
          (fun acc s ->
            match s with
            | "." | "" -> acc
            | ".." -> ( match acc with _ :: r -> r | [] -> [])
            | s -> s :: acc)
          (List.rev (if source = "" then [] else dir))
          (String.split_on_char '/' target)
      in
      String.concat "/" (List.rev segs)
  in
  let rels_of source =
    let name =
      if source = "" then "_rels/.rels"
      else
        match Filename.dirname source with
        | "." -> "_rels/" ^ Filename.basename source ^ ".rels"
        | d -> d ^ "/_rels/" ^ Filename.basename source ^ ".rels"
    in
    match part name with
    | None -> []
    | Some r ->
        List.filter_map
          (fun e ->
            match (Xml.attr e "Id", Xml.attr e "Type", Xml.attr e "Target") with
            | Some id, Some typ, Some target when Xml.attr e "TargetMode" <> Some "External" ->
                Some (id, typ, resolve source target)
            | _ -> None)
          (Xml.find_all r "Relationship")
  in
  List.iter
    (fun (name, _) ->
      if Filename.check_suffix name ".rels" then begin
        let source = source_of name in
        if source <> "" && not (Hashtbl.mem bytes source) then
          bad "%s belongs to %s, which the package lacks." name source;
        let ids = Hashtbl.create 8 in
        match part name with
        | None -> ()
        | Some r ->
            List.iter
              (fun e ->
                (match Xml.attr e "Id" with
                | Some id when Hashtbl.mem ids id ->
                    bad "%s repeats the relationship id %s." name id
                | Some id -> Hashtbl.replace ids id ()
                | None -> bad "%s has a relationship without an id." name);
                match Xml.attr e "Target" with
                | Some t when Xml.attr e "TargetMode" <> Some "External" ->
                    let p = resolve source t in
                    if not (Hashtbl.mem bytes p) then
                      bad "%s points at %s, which the package lacks." name p
                | _ -> ())
              (Xml.find_all r "Relationship")
      end)
    parts;
  let reached = Hashtbl.create 32 in
  let rec reach source =
    List.iter
      (fun (_, _, target) ->
        if not (Hashtbl.mem reached target) then (
          Hashtbl.replace reached target ();
          reach target))
      (rels_of source)
  in
  reach "";
  List.iter
    (fun (name, _) ->
      if
        name <> "[Content_Types].xml"
        && (not (Filename.check_suffix name ".rels"))
        && not (Hashtbl.mem reached name)
      then bad "%s is an orphan: no relationship reaches it." name)
    parts;
  (* ── Schema order of the strict parts ── *)
  Hashtbl.iter
    (fun name root ->
      if
        String.starts_with ~prefix:"xl/worksheets/sheet" name
        || List.mem name [ "xl/workbook.xml"; "xl/styles.xml" ]
        || String.starts_with ~prefix:"xl/charts/" name
      then out := List.rev_append (order_problems name root) !out)
    xml;
  (* ── Styles ── *)
  let counted (e : Xml.element option) child =
    match e with
    | None -> 0
    | Some e ->
        let n = List.length (Xml.find_all e child) in
        (match Xml.attr e "count" with
        | Some c when int_of_string_opt c <> Some n ->
            bad "xl/styles.xml: <%s count=\"%s\"> holds %d." (Xml.local e.name) c n
        | _ -> ());
        n
  in
  let cell_xfs, dxfs =
    match part "xl/styles.xml" with
    | None ->
        bad "The package has no xl/styles.xml.";
        (0, 0)
    | Some s ->
        let fmts = Xml.find s "numFmts" in
        ignore (counted fmts "numFmt");
        let declared =
          match fmts with
          | None -> []
          | Some f ->
              List.filter_map
                (fun e -> Option.bind (Xml.attr e "numFmtId") int_of_string_opt)
                (Xml.elements f)
        in
        let fonts = counted (Xml.find s "fonts") "font" in
        let fills = counted (Xml.find s "fills") "fill" in
        let borders = counted (Xml.find s "borders") "border" in
        let style_xfs = counted (Xml.find s "cellStyleXfs") "xf" in
        let xfs = Xml.find s "cellXfs" in
        let n = counted xfs "xf" in
        let dxfs = counted (Xml.find s "dxfs") "dxf" in
        let in_range what limit (e : Xml.element) k =
          match Option.bind (Xml.attr e k) int_of_string_opt with
          | Some i when i >= 0 && i < limit -> ()
          | Some i ->
              bad "xl/styles.xml: a cell format's %s %d is out of range (%d %s)." k i limit what
          | None -> ()
        in
        Option.iter
          (fun x ->
            List.iter
              (fun e ->
                in_range "fonts" fonts e "fontId";
                in_range "fills" fills e "fillId";
                in_range "borders" borders e "borderId";
                in_range "cell style formats" style_xfs e "xfId";
                match Option.bind (Xml.attr e "numFmtId") int_of_string_opt with
                | Some id when id >= 164 && not (List.mem id declared) ->
                    bad "xl/styles.xml: number format %d is not declared." id
                | _ -> ())
              (Xml.find_all x "xf"))
          xfs;
        (n, dxfs)
  in
  (* ── Shared strings ── *)
  let strings =
    match part "xl/sharedStrings.xml" with
    | None -> 0
    | Some s ->
        let n = List.length (Xml.find_all s "si") in
        (match Xml.attr s "uniqueCount" with
        | Some c when int_of_string_opt c <> Some n ->
            bad "xl/sharedStrings.xml: uniqueCount %s, but it holds %d strings." c n
        | _ -> ());
        n
  in
  (* ── The workbook: sheets and defined names ── *)
  let workbook =
    List.find_map
      (fun (_, typ, target) ->
        if Filename.basename typ = "officeDocument" then Some target else None)
      (rels_of "")
  in
  let sheet_names, sheet_parts =
    match Option.bind workbook part with
    | None ->
        bad "The package has no workbook.";
        ([], [])
    | Some wb ->
        let wb_name = Option.get workbook in
        let rels = rels_of wb_name in
        let sheets =
          match Xml.find wb "sheets" with Some s -> Xml.find_all s "sheet" | None -> []
        in
        if sheets = [] then bad "%s has no sheets." wb_name;
        let seen = Hashtbl.create 8 and ids = Hashtbl.create 8 in
        let entries =
          List.filter_map
            (fun e ->
              let name = Option.value ~default:"" (Xml.attr e "name") in
              let len = Utf8.length name in
              if name = "" then bad "%s: a sheet has no name." wb_name
              else if len > 31 then
                bad "%s: the sheet name %s has %d characters; Excel takes 31." wb_name
                  (Text.quote name) len
              else if String.exists bad_sheet_char name then
                bad "%s: the sheet name %s holds a character Excel refuses." wb_name
                  (Text.quote name)
              else if String.lowercase_ascii name = "history" then
                bad "%s: Excel reserves the sheet name History." wb_name
              else if name.[0] = '\'' || name.[String.length name - 1] = '\'' then
                bad "%s: the sheet name %s starts or ends with an apostrophe." wb_name
                  (Text.quote name)
              else if Hashtbl.mem seen (String.lowercase_ascii name) then
                bad "%s: two sheets are named %s." wb_name (Text.quote name);
              Hashtbl.replace seen (String.lowercase_ascii name) ();
              (match Xml.attr e "sheetId" with
              | Some id when Hashtbl.mem ids id -> bad "%s repeats sheetId %s." wb_name id
              | Some id -> Hashtbl.replace ids id ()
              | None -> bad "%s: sheet %s has no sheetId." wb_name (Text.quote name));
              match Xml.attr e "r:id" with
              | None ->
                  bad "%s: sheet %s has no relationship." wb_name (Text.quote name);
                  None
              | Some rid -> (
                  match List.find_opt (fun (id, _, _) -> id = rid) rels with
                  | Some (_, typ, target) when Filename.basename typ = "worksheet" ->
                      Some (name, target)
                  | _ ->
                      bad "%s: sheet %s names %s, which is no worksheet relationship." wb_name
                        (Text.quote name) rid;
                      None))
            sheets
        in
        let names = List.map fst entries in
        let count = List.length sheets in
        (match Xml.find wb "definedNames" with
        | None -> ()
        | Some d ->
            let scopes = Hashtbl.create 16 in
            List.iter
              (fun e ->
                let name = Option.value ~default:"" (Xml.attr e "name") in
                let local = Xml.attr e "localSheetId" in
                let valid =
                  List.mem name
                    [ "_xlnm.Print_Area"; "_xlnm.Print_Titles"; "_xlnm._FilterDatabase" ]
                  || Parse.definable name && name <> ""
                     && String.for_all
                          (function
                            | 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' | '.' -> true | _ -> false)
                          name
                     && match name.[0] with 'A' .. 'Z' | 'a' .. 'z' | '_' -> true | _ -> false
                in
                if not valid then
                  bad "%s: %s is not a name Excel can define." wb_name (Text.quote name);
                let scope = (String.lowercase_ascii name, local) in
                if Hashtbl.mem scopes scope then
                  bad "%s defines %s twice in one scope." wb_name (Text.quote name);
                Hashtbl.replace scopes scope ();
                (match local with
                | Some l -> (
                    match int_of_string_opt l with
                    | Some i when i >= 0 && i < count -> ()
                    | _ ->
                        bad "%s: %s belongs to sheet %s, which does not exist." wb_name
                          (Text.quote name) l)
                | None -> ());
                let refers = Xml.text e in
                if String.trim refers = "" then
                  bad "%s: %s refers to nothing." wb_name (Text.quote name);
                List.iter
                  (fun s ->
                    if not (List.mem s names) then
                      bad "%s: %s refers to the sheet %s, which does not exist." wb_name
                        (Text.quote name) (Text.quote s))
                  (sheets_named refers);
                if sheets_named refers = [] && String.trim refers <> "" then
                  bad "%s: %s refers to no sheet." wb_name (Text.quote name))
              (Xml.find_all d "definedName"));
        (names, entries)
  in
  ignore sheet_names;
  (* ── Every worksheet ── *)
  List.iter
    (fun (sheet, name) ->
      match part name with
      | None -> ()
      | Some ws ->
          let label = Printf.sprintf "%s (%s)" name sheet in
          let min_c = ref max_int and min_r = ref max_int and max_c = ref 0 and max_r = ref 0 in
          let last_row = ref 0 in
          (match Xml.find ws "sheetData" with
          | None -> bad "%s has no sheetData." label
          | Some data ->
              List.iter
                (fun row ->
                  let r = Option.bind (Xml.attr row "r") int_of_string_opt in
                  (match r with
                  | Some r when r > !last_row -> last_row := r
                  | _ ->
                      bad "%s: rows are out of order at row %s." label
                        (Option.value ~default:"?" (Xml.attr row "r")));
                  let last_col = ref 0 in
                  List.iter
                    (fun c ->
                      let ref_ = Option.value ~default:"" (Xml.attr c "r") in
                      (match cell_of ref_ with
                      | Some (col, cr) ->
                          if Some cr <> r then
                            bad "%s: cell %s sits in row %d." label ref_ !last_row;
                          if col <= !last_col then
                            bad "%s: cells are out of order at %s." label ref_;
                          last_col := col;
                          min_c := Int.min !min_c col;
                          max_c := Int.max !max_c col;
                          min_r := Int.min !min_r cr;
                          max_r := Int.max !max_r cr
                      | None -> bad "%s: a cell's reference %s is not one." label (Text.quote ref_));
                      (match Option.bind (Xml.attr c "s") int_of_string_opt with
                      | Some s when s < 0 || s >= cell_xfs ->
                          bad "%s: cell %s has style %d; the workbook has %d." label ref_ s cell_xfs
                      | _ -> ());
                      let v = Option.map Xml.text (Xml.find c "v") in
                      (match (Xml.attr c "t", v) with
                      | Some "s", Some v -> (
                          match int_of_string_opt v with
                          | Some i when i >= 0 && i < strings -> ()
                          | _ ->
                              bad "%s: cell %s names shared string %s of %d." label ref_ v strings)
                      | Some "s", None ->
                          bad "%s: cell %s is a shared string without its index." label ref_
                      | Some "b", Some v when v <> "0" && v <> "1" ->
                          bad "%s: cell %s holds the logical %s." label ref_ v
                      | Some "e", Some v when not (List.mem_assoc v Value.codes) ->
                          bad "%s: cell %s holds the error %s." label ref_ v
                      | (None | Some "n"), Some v when float_of_string_opt v = None ->
                          bad "%s: cell %s holds %s as a number." label ref_ (Text.quote v)
                      | _ -> ());
                      match Xml.find c "f" with
                      | Some f ->
                          let t = Xml.text f in
                          if String.trim t = "" then
                            bad "%s: cell %s has an empty formula." label ref_
                          else if t.[0] = '=' then
                            bad "%s: cell %s stores its formula with =." label ref_;
                          List.iter
                            (fun fn ->
                              bad "%s: cell %s calls %s without its _xlfn. prefix." label ref_ fn)
                            (unprefixed t)
                      | None -> ())
                    (Xml.find_all row "c"))
                (Xml.find_all data "row"));
          let used =
            if !max_c = 0 then "A1"
            else if (!min_c, !min_r) = (!max_c, !max_r) then Ast.cell_name !min_c !min_r
            else Ast.cell_name !min_c !min_r ^ ":" ^ Ast.cell_name !max_c !max_r
          in
          (match Option.bind (Xml.find ws "dimension") (fun d -> Xml.attr d "ref") with
          | Some d when d = used -> ()
          | Some d -> bad "%s declares the dimension %s; its cells span %s." label d used
          | None -> bad "%s has no dimension." label);
          List.iter
            (fun cf ->
              List.iter
                (fun rule ->
                  (match Option.bind (Xml.attr rule "dxfId") int_of_string_opt with
                  | Some d when d < 0 || d >= dxfs ->
                      bad "%s: a highlight names format %d of %d." label d dxfs
                  | _ -> ());
                  let fs = Xml.find_all rule "formula" in
                  let needs =
                    match Xml.attr rule "type" with
                    | Some ("expression" | "cellIs") -> true
                    | _ -> false
                  in
                  if needs && (fs = [] || List.exists (fun f -> String.trim (Xml.text f) = "") fs)
                  then
                    bad "%s: a highlight on %s has an empty formula." label
                      (Option.value ~default:"?" (Xml.attr cf "sqref")))
                (Xml.find_all cf "cfRule"))
            (Xml.find_all ws "conditionalFormatting");
          Option.iter
            (fun dvs ->
              (match Xml.attr dvs "count" with
              | Some c
                when int_of_string_opt c <> Some (List.length (Xml.find_all dvs "dataValidation"))
                ->
                  bad "%s: dataValidations count %s is not what it holds." label c
              | _ -> ());
              List.iter
                (fun dv ->
                  let where = Option.value ~default:"?" (Xml.attr dv "sqref") in
                  List.iter
                    (fun k ->
                      match Xml.find dv k with
                      | Some f ->
                          let t = Xml.text f in
                          let quotes =
                            String.fold_left (fun n c -> if c = '"' then n + 1 else n) 0 t
                          in
                          if Utf8.length t > 255 then
                            bad
                              "%s: the validation of %s has a formula of %d characters; Excel \
                               takes 255."
                              label where (Utf8.length t)
                          else if quotes mod 2 = 1 then
                            bad "%s: the validation of %s has unbalanced quotes." label where
                          else if String.trim t = "" then
                            bad "%s: the validation of %s has an empty formula." label where
                      | None -> ())
                    [ "formula1"; "formula2" ];
                  if Xml.attr dv "type" = Some "list" && Xml.find dv "formula1" = None then
                    bad "%s: the dropdown of %s has no list." label where;
                  match Xml.attr dv "prompt" with
                  | Some p when Utf8.length p > 255 ->
                      bad "%s: the input prompt of %s has %d characters; Excel takes 255." label
                        where (Utf8.length p)
                  | _ -> ())
                (Xml.find_all dvs "dataValidation"))
            (Xml.find ws "dataValidations");
          Option.iter
            (fun m ->
              List.iter
                (fun mc ->
                  match String.split_on_char ':' (Option.value ~default:"" (Xml.attr mc "ref")) with
                  | [ a; b ] when cell_of a <> None && cell_of b <> None -> ()
                  | _ -> bad "%s: a merged range is not one." label)
                (Xml.find_all m "mergeCell"))
            (Xml.find ws "mergeCells"))
    sheet_parts;
  List.rev !out

(* ── Tests: each check catches its defect; the writer's own output passes them all ── *)

let%fixture sound =
  [
    ( "[Content_Types].xml",
      {|<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="r"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="w"/></Types>|}
    );
    ( "_rels/.rels",
      {|<Relationships><Relationship Id="rId1" Type="x/officeDocument" Target="xl/workbook.xml"/></Relationships>|}
    );
    ( "xl/workbook.xml",
      {|<workbook xmlns:r="r"><sheets><sheet name="Log" sheetId="1" r:id="rId1"/></sheets><definedNames><definedName name="total">Log!$A$1</definedName></definedNames></workbook>|}
    );
    ( "xl/_rels/workbook.xml.rels",
      {|<Relationships><Relationship Id="rId1" Type="x/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="x/styles" Target="styles.xml"/></Relationships>|}
    );
    ( "xl/styles.xml",
      {|<styleSheet><fonts count="1"><font><sz val="10"/><name val="Arial"/></font></fonts><fills count="2"><fill/><fill/></fills><borders count="1"><border/></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="9" fontId="0" fillId="1" borderId="0" xfId="0"/></cellXfs><dxfs count="1"><dxf/></dxfs></styleSheet>|}
    );
    ( "xl/worksheets/sheet1.xml",
      {|<worksheet><dimension ref="A1:B2"/><sheetData><row r="1"><c r="A1" s="1"><f>SUM(B1:B2)</f><v>3</v></c><c r="B1"><v>1</v></c></row><row r="2"><c r="B2" s="1"><f>_xlfn.MAXIFS(B1:B1,B1:B1,"&gt;0")</f><v>2</v></c></row></sheetData><conditionalFormatting sqref="B2"><cfRule type="expression" dxfId="0" priority="1"><formula>B2&gt;1</formula></cfRule></conditionalFormatting><dataValidations count="1"><dataValidation type="list" sqref="B1"><formula1>"a,b"</formula1></dataValidation></dataValidations></worksheet>|}
    );
  ]

let%fixture broken edit = check (List.map (fun (n, b) -> (n, edit n b)) sound)
let%fixture replace part sub by n b = if n = part then Text.replace_all b ~sub ~by else b
let%test "a sound package passes" = check sound = []

let%test "each repair trigger is caught" =
  let caught part sub by needle =
    List.exists (fun m -> Text.contains m needle) (broken (replace part sub by))
  in
  let sheet = "xl/worksheets/sheet1.xml" and wb = "xl/workbook.xml" in
  (* Formualizer refused Go's <dimension ref="A1"> on every sheet. *)
  caught sheet {|ref="A1:B2"|} {|ref="A1"|} "declares the dimension A1"
  (* Excel's repair prompt over a highlight whose formula was empty. *)
  && caught sheet "<formula>B2&gt;1</formula>" "<formula></formula>" "empty formula"
  (* Lists over 255 characters and stray quotes. *)
  && caught sheet {|"a,b"|} ("\"" ^ String.make 260 'x' ^ "\"") "Excel takes 255"
  && caught sheet {|"a,b"|} {|"a,"b"|} "unbalanced quotes"
  && caught sheet {|r="B2" s="1"|} {|r="B2" s="7"|} "has style 7"
  && caught sheet "_xlfn.MAXIFS" "MAXIFS" "without its _xlfn. prefix"
  && caught sheet "<f>SUM" "<f>=SUM" "with ="
  && caught sheet {|<row r="2">|} {|<row r="1">|} "out of order"
  && caught sheet {|dxfId="0"|} {|dxfId="3"|} "names format 3"
  && caught sheet "</dataValidations>" "</dataValidations><sheetPr/>" "schema order"
  && caught sheet "<sheetData>" "<sheetData><row" "not well-formed"
  && caught wb {|name="Log"|} {|name="History"|} "reserves the sheet name History"
  && caught wb {|name="Log"|} {|name="A:B"|} "character Excel refuses"
  && caught wb {|name="total"|} {|name="A1"|} "not a name Excel can define"
  && caught wb "Log!$A$1" "Gone!$A$1" "does not exist"
  && caught "xl/styles.xml" {|<cellXfs count="2">|} {|<cellXfs count="3">|} "holds 2"
  && caught "xl/styles.xml" {|numFmtId="9"|} {|numFmtId="170"|} "not declared"
  && caught "xl/styles.xml" "<sz val=\"10\"/><name" "<name val=\"x\"/><sz val=\"10\"/><name"
       "schema order"
  && caught "[Content_Types].xml" {|<Default Extension="xml" ContentType="application/xml"/>|} ""
       "no content type"
  && caught "xl/_rels/workbook.xml.rels" "styles.xml" "nostyles.xml" "lacks"
  && caught "xl/_rels/workbook.xml.rels"
       {|<Relationship Id="rId2" Type="x/styles" Target="styles.xml"/>|} "" "orphan"

let%test "sheet names in formulas and names, outside text" =
  sheets_named {|OFFSET('My ''x'''!$A$1,0,0)+Log!A1&"Fake!A1"|} = [ "My 'x'"; "Log" ]
  && unprefixed {|IFNA(A1,0)+"MAXIFS(x)"|} = [ "IFNA" ]
  && unprefixed "_xlfn.IFNA(A1,0)" = []
  && List.sort compare
       (unprefixed {|maxifs(A:A,B:B,">0")+XIFNA(1)+IFS(TRUE,1)+"a""IFNA(""b"+IFNA(2)|})
     = [ "IFNA"; "IFS"; "MAXIFS" ]
  && unprefixed {|"IFNA("&XIFNA(1)&A.IFNA(2)|} = []
