open Lfm_base
module W = Workbook

module Cells = Hashtbl.Make (struct
  type t = int * int

  let equal ((a : int), (b : int)) (c, d) = a = c && b = d

  (* Mixed, so a column's cells do not share the table's low bits. *)
  let hash (c, r) =
    let h = (r * 0x9E3779B1) + (c * 0x85EBCA77) in
    h lxor (h lsr 16)
end)

type mark = { op : string; value : float; cond : Ast.t option; mstyle : string }

type spec = {
  text : string;
  input : bool;
  default : W.raw;
  formula : Ast.t option;
  source : string;
  typ : string;
  style : string;
  name : string;
  values : string list;
  from : string;
  marks : mark list;
  note : string;
  merge : int;
  path : string;
  ruled : bool;
}

type table = { columns : W.column list; first : int; last : int }

type chart = {
  ctype : string;
  title : string;
  labels : Ast.area;
  values : Ast.area;
  at : string;
  width : int;
  height : int;
}

type sheet = {
  key : string;
  name : string;
  kind : string;
  hidden : bool;
  cells : spec Cells.t;
  order : (int * int) list;
  widths : (int * float) list;
  freeze : int;
  charts : chart list;
  table : table option;
}

type target = { tsheet : string; pos : int * int; area : Ast.area option }

type t = {
  edition : W.edition;
  sheets : sheet list;
  by_key : (string, sheet) Hashtbl.t;
  by_name : (string, sheet) Hashtbl.t;
  names : (string, target) Hashtbl.t;
  words : (string, string) Hashtbl.t;
  today : int;
}

let max_width = 255.

let blank =
  {
    text = "";
    input = false;
    default = W.Null;
    formula = None;
    source = "";
    typ = "";
    style = "";
    name = "";
    values = [];
    from = "";
    marks = [];
    note = "";
    merge = 0;
    path = "";
    ruled = false;
  }

let date s =
  let digits a b = String.for_all (function '0' .. '9' -> true | _ -> false) (String.sub s a b) in
  if
    String.length s <> 10
    || s.[4] <> '-'
    || s.[7] <> '-'
    || not (digits 0 4 && digits 5 2 && digits 8 2)
  then None
  else
    let y = int_of_string (String.sub s 0 4)
    and m = int_of_string (String.sub s 5 2)
    and d = int_of_string (String.sub s 8 2) in
    if m < 1 || m > 12 || d < 1 || d > Serial.days_in_month y m then None
    else Some (Serial.of_date y m d)

let word ed (v : W.raw) =
  match v with
  | W.Str s when String.length s > 1 && s.[0] = '@' -> (
      match Hashtbl.find_opt ed.words (String.sub s 1 (String.length s - 1)) with
      | Some w -> W.Str w
      | None -> v)
  | v -> v

let parse_pos s =
  match Parse.parse s with
  | Ok (Ref { sheet = None; here = false; cell; _ }) -> Ok (cell.col, cell.row)
  | _ -> Error (Printf.sprintf "%s is not a cell position like B4" (Text.quote s))

let value_rule s =
  List.find_map
    (fun op ->
      match Text.drop_prefix ~prefix:op s with
      | Some rest -> Option.map (fun v -> (op, v)) (Value.number_of_text rest)
      | None -> None)
    [ ">="; "<="; "<>"; ">"; "<"; "=" ]

let abs_cell col row = { Ast.col; row; abs_col = true; abs_row = true }

let strip prefix s =
  if String.starts_with ~prefix s then
    Some (String.sub s (String.length prefix) (String.length s - String.length prefix))
  else None

(* Placeholders of formulas on [sheet]. *)
let resolver ed (sheet_key : string) (table : table option) : Parse.resolver =
 fun name ->
  match strip "@" name with
  | Some key -> (
      match Hashtbl.find_opt ed.words key with
      | Some w -> Ok (Ast.Str w)
      | None -> Error (Printf.sprintf "[@%s] names no word; add it to words" key))
  | None -> (
      match strip "." name with
      | Some col -> (
          match table with
          | None ->
              Error
                (Printf.sprintf "[.%s] names a column of this row, but %s is not a table" col
                   sheet_key)
          | Some _ -> (
              match Hashtbl.find_opt ed.names (sheet_key ^ "." ^ col) with
              | Some { area = Some a; _ } ->
                  Ok
                    (Ast.Ref
                       {
                         sheet = None;
                         cell = { col = a.first.col; row = 0; abs_col = false; abs_row = false };
                         here = true;
                         name = None;
                       })
              | _ -> Error (Printf.sprintf "[.%s]: %s has no column %s" col sheet_key col)))
      | None -> (
          match Hashtbl.find_opt ed.names name with
          | None ->
              Error (Printf.sprintf "[%s] names no table column (sheet.column) or named cell" name)
          | Some { area = Some a; _ } -> Ok (Ast.Area a)
          | Some { tsheet; pos = col, row; _ } ->
              Ok
                (Ast.Ref
                   {
                     sheet = Some tsheet;
                     cell = abs_cell col row;
                     here = false;
                     (* The file defines it: buyers read =income-spent. *)
                     name = (if Parse.definable name then Some name else None);
                   })))

let make ~now (w : W.t) (e : W.edition) =
  let words = Hashtbl.create 16 in
  List.iter (fun (k, t) -> Hashtbl.replace words k (W.text_in t e.language)) w.words;
  let problems = ref [] in
  let report path message fix = problems := { W.path; message; fix } :: !problems in
  let today =
    if w.today = "" then now
    else
      match date w.today with
      | Some d -> d
      | None ->
          report "today"
            (Printf.sprintf "today %s is not a date like 2026-10-19." (Text.quote w.today))
            "Give the date TODAY() means in checks and previews, so the expected values stay fixed.";
          now
  in
  let lang = e.language in
  let names = Hashtbl.create 32 in
  let ed0 =
    {
      edition = e;
      sheets = [];
      by_key = Hashtbl.create 8;
      by_name = Hashtbl.create 8;
      names;
      words;
      today;
    }
  in
  (* First pass: names and shapes, so formulas may refer to any sheet. *)
  List.iteri
    (fun i (s : W.sheet) ->
      let path = Printf.sprintf "sheets[%d]" i in
      let name = W.text_in s.name lang in
      match s.kind with
      | "table" ->
          List.iteri
            (fun c (col : W.column) ->
              let a =
                {
                  Ast.sheet = Some name;
                  first = abs_cell (c + 1) 2;
                  last = abs_cell (c + 1) (1 + s.rows);
                }
              in
              Hashtbl.replace names
                (s.key ^ "." ^ col.ckey)
                { tsheet = name; pos = (c + 1, 2); area = Some a })
            s.columns
      | "form" ->
          List.iteri
            (fun c (cell : W.cell) ->
              if cell.name <> "" then
                Hashtbl.replace names cell.name { tsheet = name; pos = (3, c + 3); area = None })
            s.cells
      | "report" ->
          List.iteri
            (fun c (cell : W.cell) ->
              if cell.name <> "" then
                match parse_pos cell.pos with
                | Ok p -> Hashtbl.replace names cell.name { tsheet = name; pos = p; area = None }
                | Error m ->
                    report
                      (Printf.sprintf "%s.cells[%d].at" path c)
                      m "Give the cell's position as A1.")
            s.cells
      | _ -> ())
    w.sheets;
  let parse ~key ~table path src =
    match Parse.parse ~resolve:(resolver ed0 key table) src with
    | Ok n -> Some n
    | Error err ->
        report path
          (Printf.sprintf "Formula %s: %s." src err)
          "Write formulas in English with commas, as the file stores them; name columns and cells \
           with placeholders: [log.amount], [.amount] for this row, [income].";
        None
  in
  let marks_of ~key ~table path (hs : W.highlight list) =
    List.mapi
      (fun i (h : W.highlight) ->
        let cond = String.trim h.cond in
        let m = { op = ""; value = 0.; cond = None; mstyle = h.style } in
        match value_rule cond with
        | Some (op, v) -> { m with op; value = v }
        | None ->
            if String.starts_with ~prefix:"=" cond then
              { m with cond = parse ~key ~table (Printf.sprintf "%s[%d].if" path i) cond }
            else (
              report
                (Printf.sprintf "%s[%d].if" path i)
                (Printf.sprintf
                   "Highlight condition %s is neither a comparison like <0 nor a formula."
                   (Text.quote cond))
                "Write <0, >=100, or a formula such as =[.spent]>[.budget].";
              m))
      hs
  in
  let choices path (values : W.text_list) from =
    if from = "" then
      ( List.map
          (fun v ->
            match strip "@" v with
            | Some key -> (
                match Hashtbl.find_opt words key with
                | Some w -> w
                | None ->
                    report (path ^ ".values")
                      (Printf.sprintf "@%s names no word." key)
                      "Add it to words, with its text per language.";
                    "")
            | None -> v)
          (W.list_in values lang),
        "" )
    else
      match Hashtbl.find_opt names from with
      | Some { area = Some a; _ } -> ([], Print.formula (Ast.Area a))
      | _ ->
          report (path ^ ".from")
            (Printf.sprintf "from %s names no table column." (Text.quote from))
            "Name the column the choices come from as sheet.column, such as categories.name.";
          ([], "")
  in
  let cell_spec ~key ~table path (cell : W.cell) =
    let formula, source, style =
      if cell.formula <> "" then
        ( parse ~key ~table (path ^ ".formula") cell.formula,
          cell.formula,
          if cell.style = "" then "output" else cell.style )
      else (None, "", cell.style)
    in
    let values, from = choices path cell.values cell.from in
    {
      blank with
      typ = cell.typ;
      style;
      name = cell.name;
      text = W.text_in cell.text lang;
      note = W.text_in cell.note lang;
      merge = cell.merge;
      formula;
      source;
      default = (match cell.value with W.Null -> W.Null | v -> word ed0 (W.localized v lang));
      values;
      from;
      marks = marks_of ~key ~table (path ^ ".highlight") cell.highlight;
      path;
    }
  in
  let too_wide path sheet col width =
    if width > max_width then
      report path
        (Printf.sprintf "Column %s of %s is %s characters wide; Excel holds at most 255."
           (Ast.column_name col) sheet (Value.general width))
        "Make the column 255 characters or narrower; long texts wrap in a narrower column."
  in
  (* An input's note becomes its input prompt, which Excel holds to 255 characters. *)
  let prompt path (sp : spec) =
    let n = Utf8.length sp.note in
    if sp.input && n > 255 then
      report (path ^ ".note")
        (Printf.sprintf
           "The note of an input has %d characters; Excel shows at most 255 when the cell is \
            selected."
           n)
        "Shorten the note; put the longer explanation on the guide sheet."
  in
  let sheets =
    List.mapi
      (fun i (s : W.sheet) ->
        let path = Printf.sprintf "sheets[%d]" i in
        let name = W.text_in s.name lang in
        let cells = Cells.create (max 16 (List.length s.cells + List.length s.lines)) in
        let order = ref [] in
        let put p sp =
          if not (Cells.mem cells p) then order := p :: !order;
          Cells.replace cells p sp
        in
        let table =
          if s.kind = "table" then Some { columns = s.columns; first = 2; last = 1 + s.rows }
          else None
        in
        let key = s.key in
        let widths = ref [] and charts = ref [] in
        (match s.kind with
        | "guide" ->
            widths := [ (1, 100.) ];
            List.iteri
              (fun r line ->
                let text = W.text_in line lang in
                let text, style =
                  match (strip "# " text, strip "## " text) with
                  | Some t, _ -> (t, "title")
                  | None, Some t -> (t, "heading")
                  | None, None -> (text, "note")
                in
                put (1, r + 1) { blank with text; style })
              s.lines
        | "form" ->
            widths := [ (1, 2.); (2, 34.); (3, 22.); (4, 48.) ];
            put (2, 1) { blank with text = name; style = "title" };
            List.iteri
              (fun c (cell : W.cell) ->
                let cp = Printf.sprintf "%s.cells[%d]" path c in
                let row = c + 3 in
                put (2, row) { blank with text = W.text_in cell.label lang; style = "label" };
                let sp = cell_spec ~key ~table cp cell in
                let sp =
                  if sp.formula = None then
                    { sp with input = true; style = (if sp.style = "" then "input" else sp.style) }
                  else sp
                in
                prompt cp sp;
                put (3, row) sp;
                let note = W.text_in cell.note lang in
                if note <> "" then put (4, row) { blank with text = note; style = "note" })
              s.cells
        | "report" ->
            List.iteri
              (fun c w ->
                too_wide (Printf.sprintf "%s.widths[%d]" path c) name (c + 1) w;
                widths := (c + 1, w) :: !widths)
              s.widths;
            widths := List.rev !widths;
            List.iteri
              (fun c (cell : W.cell) ->
                let cp = Printf.sprintf "%s.cells[%d]" path c in
                match parse_pos cell.pos with
                | Error m ->
                    if cell.name = "" then report (cp ^ ".at") m "Give the cell's position as A1."
                | Ok p ->
                    let sp = cell_spec ~key ~table cp cell in
                    let sp =
                      if sp.formula = None && sp.text = "" && cell.value <> W.Null then
                        {
                          sp with
                          input = true;
                          style = (if sp.style = "" then "input" else sp.style);
                        }
                      else sp
                    in
                    if Cells.mem cells p then
                      report (cp ^ ".at")
                        (Printf.sprintf "Two cells sit at %s." cell.pos)
                        "Give each cell its own position.";
                    prompt cp sp;
                    put p sp)
              s.cells;
            charts :=
              List.mapi
                (fun c (ch : W.chart) ->
                  let cp = Printf.sprintf "%s.charts[%d]" path c in
                  let area what src =
                    match Parse.parse ~resolve:(resolver ed0 key table) src with
                    | Ok (Ast.Area a) -> a
                    | _ ->
                        report
                          (cp ^ "." ^ what)
                          (Printf.sprintf "Chart %s %s is not a range." what (Text.quote src))
                          "Name a table column, such as [categories.spent].";
                        { Ast.sheet = None; first = abs_cell 1 1; last = abs_cell 1 1 }
                  in
                  let labels = area "labels" ch.labels in
                  let values = area "values" ch.values in
                  (match parse_pos ch.at with
                  | Error m -> report (cp ^ ".at") m "Give the chart's top-left cell as A1."
                  | Ok _ -> ());
                  {
                    ctype = ch.ctype;
                    title = W.text_in ch.title lang;
                    labels;
                    values;
                    at = ch.at;
                    width = ch.cwidth;
                    height = ch.cheight;
                  })
                s.charts
        | "table" ->
            let t = Option.get table in
            List.iteri
              (fun c (col : W.column) ->
                let cp = Printf.sprintf "%s.columns[%d]" path c in
                let width =
                  if col.cwidth <> 0. then col.cwidth
                  else
                    match col.ctype with
                    | "date" -> 12.
                    | "money" -> 13.
                    | "number" -> 11.
                    | "percent" -> 9.
                    | "enum" -> 18.
                    | _ -> 24.
                in
                let title = W.text_in col.ctitle lang in
                (* A header may wrap between words, never inside one: the column fits the
                   header's longest word in bold. *)
                let width =
                  List.fold_left
                    (fun w word -> Float.max w ((float (Utf8.length word) *. 1.15) +. 2.))
                    width (Text.words title)
                in
                too_wide (cp ^ ".width") name (c + 1) width;
                widths := (c + 1, width) :: !widths;
                (* The header takes its column's type, so it aligns with the figures below. *)
                put
                  (c + 1, 1)
                  {
                    blank with
                    text = title;
                    style = "heading";
                    typ = col.ctype;
                    note = W.text_in col.cnote lang;
                  };
                let node =
                  if col.cformula <> "" then parse ~key ~table (cp ^ ".formula") col.cformula
                  else None
                in
                let values, from = choices cp col.cvalues col.cfrom in
                let marks = marks_of ~key ~table (cp ^ ".highlight") col.chighlight in
                (* Every row of a column shares its spec. *)
                let sp =
                  {
                    blank with
                    typ = col.ctype;
                    name = col.ckey;
                    values;
                    from;
                    marks;
                    path = cp;
                    note = W.text_in col.cnote lang;
                    ruled = true;
                  }
                in
                let sp =
                  match node with
                  | Some n -> { sp with formula = Some n; source = col.cformula; style = "output" }
                  | None -> { sp with input = true; style = "input" }
                in
                prompt cp sp;
                for r = t.first to t.last do
                  put (c + 1, r) sp
                done)
              s.columns;
            widths := List.rev !widths
        | _ -> ());
        {
          key;
          name;
          kind = s.kind;
          hidden = s.hidden;
          cells;
          order = List.rev !order;
          widths = !widths;
          freeze = (if s.kind = "table" then 1 else 0);
          charts = !charts;
          table;
        })
      w.sheets
  in
  let ed = { ed0 with sheets } in
  List.iter
    (fun s ->
      Hashtbl.replace ed.by_key s.key s;
      Hashtbl.replace ed.by_name s.name s)
    sheets;
  (ed, List.rev !problems)

let formula_count ed =
  List.fold_left
    (fun n s -> Cells.fold (fun _ sp n -> if sp.formula <> None then n + 1 else n) s.cells n)
    0 ed.sheets

let%test "dates: the calendar's days only" =
  date "2026-10-01" = Some (Serial.of_date 2026 10 1)
  && date "2026-02-29" = None
  && date "2026-1-01" = None
  && date "01.10.2026" = None

let%test "positions and value rules" =
  parse_pos "B4" = Ok (2, 4)
  && parse_pos "$C$7" = Ok (3, 7)
  && Result.is_error (parse_pos "Log!A1")
  && Result.is_error (parse_pos "nope")
  && value_rule "<0" = Some ("<", 0.)
  && value_rule ">= 100" = Some (">=", 100.)
  && value_rule "=[.a]>1" = None
