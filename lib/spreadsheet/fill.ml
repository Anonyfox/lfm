open Lfm_base
module W = Workbook
module L = Layout

module Key = Hashtbl.Make (struct
  type t = string * int * int

  let equal (a, (b : int), (c : int)) (d, e, f) = b = e && c = f && String.equal a d

  let hash (s, c, r) =
    let h = Hashtbl.hash s + (r * 0x9E3779B1) + (c * 0x85EBCA77) in
    h lxor (h lsr 16)
end)

type t = { layout : L.t; dataset : string; inputs : Value.t Key.t; book : Book.t }

let content (ed : L.t) inputs =
  (* Cells are read sheet by sheet: the last sheet found is kept. *)
  let last = ref ("", None) in
  let sheet_named name =
    let n, l = !last in
    if n == name then l
    else
      let l = Hashtbl.find_opt ed.by_name name in
      last := (name, l);
      l
  in
  fun sheet col row : Book.content ->
    match Key.find_opt inputs (sheet, col, row) with
    | Some v -> Const v
    | None -> (
        match sheet_named sheet with
        | None -> Empty
        | Some l -> (
            match L.Cells.find_opt l.cells (col, row) with
            | None -> Empty
            | Some { formula = Some n; _ } -> Formula n
            | Some { text = ""; _ } -> Empty
            | Some sp -> Const (Value.Text sp.text)))

let book_of (ed : L.t) content =
  (* A whole table column, as a placeholder names it, is kept from its first read. *)
  let keep sheet _ r1 _ r2 =
    match Hashtbl.find_opt ed.by_name sheet with
    | Some { table = Some t; _ } -> r1 = t.first && r2 = t.last
    | _ -> false
  in
  Book.create ~keep ~today:ed.today
    ~sheets:(List.map (fun (l : L.sheet) -> l.name) ed.sheets)
    content

let of_raw raw ~typ ~lang =
  match W.localized raw lang with
  | W.Null -> Ok Value.Blank
  | Num f ->
      if typ = "date" then
        Error
          (Printf.sprintf "%s is a number where a date like 2026-10-01 belongs" (Value.general f))
      else Ok (Value.Number f)
  | Bool b -> Ok (Logical b)
  | Str s ->
      if typ = "date" then
        match L.date s with
        | Some d -> Ok (Number (float d))
        | None -> Error (Printf.sprintf "%s is not a date like 2026-10-01" (Text.quote s))
      else if typ = "money" || typ = "number" || typ = "percent" then
        Error (Printf.sprintf "%s is text where a number belongs" (Text.quote s))
      else Ok (Text s)
  | (Localized _ | Other _) as v -> Error (W.raw_to_string v ^ " cannot fill a cell")

let fix_data = "Give dates as 2026-10-01, amounts as numbers."

let fill (ed : L.t) (w : W.t) name =
  let inputs = Key.create 256 in
  let problems = ref [] in
  let report path message fix = problems := { W.path; message; fix } :: !problems in
  let data =
    Option.value (List.assoc_opt name w.datasets) ~default:{ W.tables = []; dcells = [] }
  in
  let lang = ed.edition.language in
  List.iteri
    (fun i (s : W.sheet) ->
      let l = List.nth ed.sheets i in
      match l.table with
      | Some t ->
          let rows, path =
            match List.assoc_opt s.key data.tables with
            | Some r -> (r, Printf.sprintf "datasets.%s.tables.%s" name s.key)
            | None -> (s.seed, Printf.sprintf "sheets[%d].seed" i)
          in
          let room = t.last - t.first + 1 in
          let rows =
            if List.length rows > room then (
              report path
                (Printf.sprintf "%d rows do not fit the %d rows of %s." (List.length rows) room
                   s.key)
                "Raise rows on the sheet, or shorten the data.";
              List.filteri (fun k _ -> k < room) rows)
            else rows
          in
          List.iteri
            (fun r row ->
              List.iter
                (fun (key, raw) ->
                  let at = Printf.sprintf "%s[%d].%s" path r key in
                  match List.find_index (fun (c : W.column) -> c.ckey = key) s.columns with
                  | None ->
                      report at
                        (Printf.sprintf "%s has no column %s." s.key (Text.quote key))
                        "Use the column keys of the sheet."
                  | Some c -> (
                      let col = List.nth s.columns c in
                      if col.cformula <> "" then
                        report at
                          (Printf.sprintf "Column %s is computed; data cannot fill it." key)
                          "Remove the value; the formula computes it."
                      else
                        match of_raw (L.word ed (W.localized raw lang)) ~typ:col.ctype ~lang with
                        | Ok v -> Key.replace inputs (l.name, c + 1, t.first + r) v
                        | Error m -> report at m fix_data))
                row)
            rows
      | None ->
          List.iter
            (fun ((col, row) as p) ->
              let sp = L.Cells.find l.cells p in
              if sp.input then
                let raw =
                  match List.assoc_opt sp.name data.dcells with
                  | Some v when sp.name <> "" -> v
                  | _ -> sp.default
                in
                if raw <> W.Null then
                  match of_raw (L.word ed (W.localized raw lang)) ~typ:sp.typ ~lang with
                  | Ok v -> Key.replace inputs (l.name, col, row) v
                  | Error m ->
                      report (Printf.sprintf "datasets.%s.cells.%s" name sp.name) m fix_data)
            l.order)
    w.sheets;
  List.iter
    (fun cell ->
      match Hashtbl.find_opt ed.names cell with
      | Some { area = None; _ } -> ()
      | _ ->
          report
            (Printf.sprintf "datasets.%s.cells.%s" name cell)
            (Printf.sprintf "%s names no input cell." (Text.quote cell))
            "Fill named cells of forms and reports here; tables go under tables.")
    (List.sort compare (List.map fst data.dcells));
  let book = book_of ed (content ed inputs) in
  ({ layout = ed; dataset = name; inputs; book }, List.rev !problems)

let value b (l : L.sheet) col row = Book.value b.book l.name col row

let error_hint : Value.error -> string = function
  | Div0 ->
      "Guard the division: IFERROR(a/b, 0), or IF(b=0, 0, a/b). The blank template must show no \
       errors."
  | Na -> "A lookup found nothing; wrap it in IFERROR with what the cell should show instead."
  | Value ->
      "A value has the wrong type: text where a number or date belongs, or a range where one value \
       belongs."
  | _ -> "Fix the formula so it computes a value for every dataset, the blank template included."

let lookup b key =
  let ed = b.layout in
  match String.index_opt key '!' with
  | Some i -> (
      let sheet = String.sub key 0 i
      and cell = String.sub key (i + 1) (String.length key - i - 1) in
      match (Hashtbl.find_opt ed.by_key sheet, L.parse_pos cell) with
      | Some l, Ok (c, r) -> Some (value b l c r)
      | _ -> None)
  | None -> (
      match String.index_opt key '[' with
      | Some i -> (
          let base = String.sub key 0 i in
          let rest = String.sub key (i + 1) (String.length key - i - 1) in
          let n =
            if String.ends_with ~suffix:"]" rest then
              int_of_string_opt (String.sub rest 0 (String.length rest - 1))
            else None
          in
          match (n, Hashtbl.find_opt ed.names base) with
          | Some n, Some { area = Some a; _ } -> (
              let sheet =
                match String.index_opt base '.' with Some j -> String.sub base 0 j | None -> base
              in
              match Hashtbl.find_opt ed.by_key sheet with
              | Some l -> Some (value b l a.first.col (a.first.row + n - 1))
              | None -> None)
          | _ -> None)
      | None -> (
          match Hashtbl.find_opt ed.names key with
          | Some { area = None; tsheet; pos = c, r } ->
              Option.map (fun l -> value b l c r) (Hashtbl.find_opt ed.by_name tsheet)
          | _ -> None))

let tolerance = 0.005

let matches (got : Value.t) (want : W.raw) =
  match (want, got) with
  | Num w, Number g -> Float.abs (g -. w) < tolerance
  | Str w, g -> Value.to_string g = w
  | Bool w, Logical g -> g = w
  | _ -> false

let compute b expect =
  let ed = b.layout in
  let out = ref [] in
  let report path message fix = out := { W.path; message; fix } :: !out in
  let reported = Hashtbl.create 16 in
  let once k =
    if Hashtbl.mem reported k then false
    else (
      Hashtbl.replace reported k ();
      true)
  in
  let cell_name (l : L.sheet) (c, r) = l.name ^ "!" ^ Ast.cell_name c r in
  List.iter
    (fun (l : L.sheet) ->
      List.iter
        (fun ((c, r) as p) ->
          let sp = L.Cells.find l.cells p in
          if sp.formula <> None then begin
            let v = Book.value b.book l.name c r in
            (match Book.cycle b.book with
            | Some cyc when once "cycle" ->
                report sp.path
                  (Printf.sprintf "%s refers to itself through %s." (cell_name l p) cyc)
                  "Break the circle: a total must not count itself."
            | _ -> ());
            match v with
            | Error e when once sp.source ->
                report (sp.path ^ ".formula")
                  (Printf.sprintf "%s computes %s with the %s data: %s" (cell_name l p)
                     (Value.code e) b.dataset sp.source)
                  (error_hint e)
            | Array _ when once sp.source ->
                report (sp.path ^ ".formula")
                  (Printf.sprintf "%s returns a list of values; only Excel 365 spills them: %s"
                     (cell_name l p) sp.source)
                  "Wrap the list in SUM, SUMPRODUCT, INDEX or another function that returns one \
                   value."
            | _ -> ()
          end)
        l.order)
    ed.sheets;
  List.iter
    (fun (l : L.sheet) ->
      List.iter
        (fun ((c, r) as p) ->
          let sp = L.Cells.find l.cells p in
          if sp.formula <> None then
            match Book.unportable b.book l.name c r with
            | Some why when once ("portable " ^ sp.source) ->
                report (sp.path ^ ".formula")
                  (Printf.sprintf "%s %s: %s" (cell_name l p) why sp.source)
                  "Every app must compute the template alike; rewrite this part of the formula."
            | _ -> ())
        l.order)
    ed.sheets;
  List.iter
    (fun (key, want) ->
      let path = "expect." ^ b.dataset ^ "." ^ key in
      match lookup b key with
      | None ->
          report path
            (Printf.sprintf "Expected value %s names no cell." (Text.quote key))
            "Name a cell (income), a table cell (log.amount[3]) or sheet!A1 by sheet key."
      | Some got ->
          if not (matches got want) then
            report path
              (Printf.sprintf "%s computes %s with the %s data, but %s is expected." key
                 (Value.to_string got) b.dataset
                 (match want with
                 | W.Num f -> Value.general f
                 | Str s -> s
                 | Bool x -> if x then "true" else "false"
                 | v -> W.raw_to_string v))
              "Fix the formula, or the expectation when the template changed on purpose.")
    (List.sort compare expect);
  List.rev !out

(* Property: any workbook the reader takes is laid out, filled and computed without an exception,
   whatever its formulas, names and datasets. *)
let%prop "any readable workbook lays out and computes [budget 400ms: 150 random workbooks]" =
  let piece =
    Fennec_hunt_prop.Gen.oneof_list
      [
        {|{"at":"B2","name":"a","formula":"=SUM([t.x])"}|};
        {|{"at":"B3","name":"b","type":"number","value":"@w"}|};
        {|{"at":"B4","formula":"=[a]/[b]"}|};
        {|{"at":"B5","formula":"=B5+1"}|};
        {|{"at":"B6","formula":"=[nope]"}|};
        {|{"at":"Z","formula":"=1"}|};
        {|{"at":"B7","formula":"=INDEX([t.x],0)"}|};
        {|{"at":"B8","type":"date","value":"2026-13-01"}|};
        {|{"at":"B9","formula":"=[t.y]","highlight":[{"if":"=[a]>1","style":"bad"}]}|};
      ]
  in
  let gen =
    Fennec_hunt_prop.Gen.(
      map
        (fun (cells, rows) ->
          Printf.sprintf
            {|{"editions":[{"key":"en","language":"en","currency":"EUR"}],"words":{"w":"7"},"sheets":[{"key":"t","name":"T","kind":"table","rows":%d,"columns":[{"key":"x","title":"X","type":"number"},{"key":"y","title":"Y","type":"number","formula":"=[.x]*2"}],"seed":[{"x":1},{"x":"a"}]},{"key":"r","name":"R","kind":"report","cells":[%s]}],"datasets":{"example":{"tables":{"t":[{"x":2},{"z":1}]},"cells":{"b":3,"q":1}}},"expect":{"example":{"a":2,"t.y[1]":4,"r!B9":true}}}|}
            rows (String.concat "," cells))
        (pair (list_size (int_range 0 6) piece) (int_range 1 4)))
  in
  Fennec_hunt_prop.forall ~count:150 ~print:Fun.id gen (fun src ->
      match W.read src with
      | Error _ -> true
      | Ok (w, _) ->
          (match W.validate w with
          | [] ->
              let ed, problems = L.make ~now:46000 w (List.hd w.editions) in
              if problems = [] then
                List.iter
                  (fun d ->
                    let f, _ = fill ed w d in
                    ignore (compute f (Option.value ~default:[] (List.assoc_opt d w.expect))))
                  [ "empty"; "example" ]
          | _ -> ());
          true)
