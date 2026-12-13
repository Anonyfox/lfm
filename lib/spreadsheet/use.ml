open Lfm_base
module L = Layout

type finding = { path : string; message : string; fix : string; warning : bool }

let numeric = function "number" | "money" | "percent" | "date" -> true | _ -> false
let name_of sheet c r = sheet ^ "!" ^ Ast.cell_name c r

(* Every reference of a formula, at the row it sits in: cells and areas. *)
let refs ~sheet ~row n =
  let cells = ref [] and areas = ref [] in
  let rec walk : Ast.t -> unit = function
    | Ref r ->
        let s = Option.value r.sheet ~default:sheet in
        cells := (s, r.cell.col, if r.here then row else r.cell.row) :: !cells
    | Area a ->
        let s = Option.value a.sheet ~default:sheet in
        areas :=
          ( s,
            min a.first.col a.last.col,
            min a.first.row a.last.row,
            max a.first.col a.last.col,
            max a.first.row a.last.row )
          :: !areas
    | Unary (_, x) -> walk x
    | Binary (_, a, b) ->
        walk a;
        walk b
    | Call (_, args) -> Array.iter (Option.iter walk) args
    | Num _ | Str _ | Bool _ | Err _ -> ()
  in
  walk n;
  (!cells, !areas)

(* The formulas of the edition, each at its cell. *)
let formula_cells (ed : L.t) =
  List.concat_map
    (fun (l : L.sheet) ->
      List.filter_map
        (fun ((c, r) as p) ->
          let sp = L.Cells.find l.cells p in
          Option.map (fun n -> (l, c, r, sp, n)) sp.formula)
        l.order)
    ed.sheets

(* ── Inputs look like inputs ── *)

let styles (ed : L.t) =
  let seen = Hashtbl.create 16 in
  List.concat_map
    (fun (l : L.sheet) ->
      if l.table <> None then []
      else
        List.filter_map
          (fun ((c, r) as p) ->
            let sp = L.Cells.find l.cells p in
            if Hashtbl.mem seen sp.path then None
            else if sp.input && sp.style <> "input" then (
              Hashtbl.replace seen sp.path ();
              Some
                {
                  path = sp.path ^ ".style";
                  message =
                    Printf.sprintf "%s is an input styled %s: buyers will not see they type there."
                      (name_of l.name c r) sp.style;
                  fix = "Leave style out (inputs take the input tint), or style it input.";
                  warning = false;
                })
            else if sp.formula <> None && sp.style = "input" then (
              Hashtbl.replace seen sp.path ();
              Some
                {
                  path = sp.path ^ ".style";
                  message =
                    Printf.sprintf
                      "%s computes a formula but is styled input: a buyer typing there loses it."
                      (name_of l.name c r);
                  fix = "Style it output or total; the input tint is for cells buyers fill.";
                  warning = false;
                })
            else None)
          l.order)
    ed.sheets

(* ── Rows grow without breaking ── *)

let partial (ed : L.t) =
  let seen = Hashtbl.create 16 in
  List.concat_map
    (fun ((l : L.sheet), c, r, (sp : L.spec), n) ->
      if Hashtbl.mem seen sp.path then []
      else (
        Hashtbl.replace seen sp.path ();
        let rec areas : Ast.t -> Ast.area list = function
          | Area a -> [ a ]
          | Unary (_, x) -> areas x
          | Binary (_, a, b) -> areas a @ areas b
          | Call (_, args) -> List.concat_map areas (List.filter_map Fun.id (Array.to_list args))
          | _ -> []
        in
        List.filter_map
          (fun (a : Ast.area) ->
            let sheet = Option.value a.sheet ~default:l.name in
            match Hashtbl.find_opt ed.by_name sheet with
            | Some ({ table = Some t; _ } as tl) ->
                let c1 = min a.first.col a.last.col and c2 = max a.first.col a.last.col in
                let r1 = min a.first.row a.last.row and r2 = max a.first.row a.last.row in
                let moving = sheet = l.name && not (a.first.abs_row && a.last.abs_row) in
                if
                  c2 <= List.length t.columns
                  && r2 >= t.first && r1 <= t.last
                  && (r1 > t.first || r2 < t.last)
                  && not moving
                then
                  let col = (List.nth t.columns (c1 - 1)).ckey in
                  Some
                    {
                      path = sp.path ^ ".formula";
                      message =
                        Printf.sprintf
                          "%s reads %s, part of the column %s.%s (rows %d to %d): rows a buyer \
                           fills past it are left out."
                          (name_of l.name c r)
                          (Print.formula (Ast.Area { a with sheet = Some sheet }))
                          tl.key col t.first t.last;
                      fix = Printf.sprintf "Name the whole column: [%s.%s]." tl.key col;
                      warning = false;
                    }
                else None
            | _ -> None)
          (areas n)))
    (formula_cells ed)

(* ── Wrong input stays local ── *)

(* Who reads a cell: formulas naming it, and formulas reading an area over it, the areas indexed by
   sheet and column so a lookup scans only those covering the column. *)
type graph = {
  direct : (string * int * int) list Fill.Key.t;
  ranges : ((int * int) * (string * int * int) list ref) list Fill.Key.t;
      (** By (sheet, column, 0): each area's rows and its readers. *)
}

let graph (ed : L.t) =
  let g = { direct = Fill.Key.create 1024; ranges = Fill.Key.create 64 } in
  let by_area = Hashtbl.create 256 in
  List.iter
    (fun ((l : L.sheet), c, r, _, n) ->
      let me = (l.name, c, r) in
      let cells, areas = refs ~sheet:l.name ~row:r n in
      List.iter
        (fun k ->
          Fill.Key.replace g.direct k (me :: Option.value ~default:[] (Fill.Key.find_opt g.direct k)))
        cells;
      List.iter
        (fun ((s, c1, r1, c2, r2) as a) ->
          match Hashtbl.find_opt by_area a with
          | Some readers -> readers := me :: !readers
          | None ->
              let readers = ref [ me ] in
              Hashtbl.replace by_area a readers;
              for col = c1 to min c2 (c1 + 255) do
                let k = (s, col, 0) in
                Fill.Key.replace g.ranges k
                  (((r1, r2), readers) :: Option.value ~default:[] (Fill.Key.find_opt g.ranges k))
              done)
        areas)
    (formula_cells ed);
  g

(* Every cell that depends on [start], in the order a breadth-first walk reaches them: nearest
   first, and the same for the same workbook. *)
let dependents g start =
  let seen = Fill.Key.create 64 in
  let order = ref [] in
  let queue = Queue.create () in
  Queue.add start queue;
  while not (Queue.is_empty queue) do
    let ((s, c, r) as k) = Queue.pop queue in
    let visit x =
      if not (Fill.Key.mem seen x) then (
        Fill.Key.replace seen x ();
        order := x :: !order;
        Queue.add x queue)
    in
    List.iter visit (List.rev (Option.value ~default:[] (Fill.Key.find_opt g.direct k)));
    List.iter
      (fun ((r1, r2), readers) -> if r >= r1 && r <= r2 then List.iter visit (List.rev !readers))
      (List.rev (Option.value ~default:[] (Fill.Key.find_opt g.ranges (s, c, 0))))
  done;
  (seen, List.rev !order)

(* The inputs to try: every numeric input of forms and reports, and per numeric input column of a
   table its first filled row (the first row when none is). *)
let targets (fill : Fill.t) =
  let ed = fill.layout in
  List.concat_map
    (fun (l : L.sheet) ->
      match l.table with
      | Some t ->
          List.filter_map
            (fun c ->
              let sp = L.Cells.find l.cells (c, t.first) in
              if sp.input && numeric sp.typ then
                let row =
                  let rec find r =
                    if r > t.last then t.first
                    else if Fill.Key.mem fill.inputs (l.name, c, r) then r
                    else find (r + 1)
                  in
                  find t.first
                in
                Some (l, c, row, sp)
              else None)
            (List.init (List.length t.columns) (fun i -> i + 1))
      | None ->
          List.filter_map
            (fun ((c, r) as p) ->
              let sp = L.Cells.find l.cells p in
              if sp.input && numeric sp.typ then Some (l, c, r, sp) else None)
            l.order)
    ed.sheets

let perturbations fill = List.length (targets fill)

let local (ed : L.t) (input : L.sheet) row (s, _, r) =
  match Hashtbl.find_opt ed.by_name s with
  | None -> false
  | Some l -> (
      l.name = input.name && l.kind <> "report"
      && match input.table with Some _ -> r = row | None -> true)

let wrong_input ?(slice = (0, 1)) (fill : Fill.t) =
  let ed = fill.layout in
  let g = graph ed in
  let base = fill.book in
  let base_content = Fill.content ed fill.inputs in
  let sink (input : L.sheet) row ((s, sc, sr) as k) =
    (match Hashtbl.find_opt ed.by_name s with
      | Some sl -> (
          match L.Cells.find_opt sl.cells (sc, sr) with
          | Some x -> x.style = "total"
          | None -> false)
      | None -> false)
    || not (local ed input row k)
  in
  List.filter_map
    (fun ((l : L.sheet), c, r, (sp : L.spec)) ->
      let affected, order = dependents g (l.name, c, r) in
      if order = [] then None
      else
        (* The changed cells by sheet and column: an area holding none is read from the book as
           it was. *)
        let changed = Fill.Key.create 16 in
        List.iter
          (fun (s, col, row) ->
            let k = (s, col, 0) in
            Fill.Key.replace changed k
              (row :: Option.value ~default:[] (Fill.Key.find_opt changed k)))
          ((l.name, c, r) :: order);
        let dirty s c1 r1 c2 r2 =
          let rec cols col =
            col <= c2
            && ((match Fill.Key.find_opt changed (s, col, 0) with
                  | Some rows -> List.exists (fun x -> x >= r1 && x <= r2) rows
                  | None -> false)
               || cols (col + 1))
          in
          cols c1
        in
        let broken value =
          let content s col row : Book.content =
            if col = c && row = r && s = l.name then Const value
            else
              match base_content s col row with
              | Formula _ as f when Fill.Key.mem affected (s, col, row) -> f
              | Formula _ -> Const (Book.value base s col row)
              | x -> x
          in
          let book = Book.derive base ~dirty content in
          List.find_map
            (fun ((s, sc, sr) as k) ->
              if not (sink l r k) then None
              else
                match Book.value book s sc sr with
                | Value.Error e -> (
                    match Book.value base s sc sr with
                    | Value.Error _ -> None
                    | _ -> Some (name_of s sc sr, Value.code e))
                | _ -> None)
            order
        in
        let what = name_of l.name c r ^ if sp.name <> "" then " (" ^ sp.name ^ ")" else "" in
        let say how (cell, code) =
          Some
            {
              path = sp.path;
              message =
                Printf.sprintf "%s in %s makes %s show %s: one wrong entry breaks a total." how what
                  cell code;
              fix =
                "Guard the input where it is first used: IF(ISNUMBER(cell), cell, 0), or IFERROR \
                 around the step that fails.";
              warning = true;
            }
        in
        match broken (Value.Text "x") with
        | Some hit -> say "Text typed" hit
        | None -> (
            match broken Value.Blank with Some hit -> say "Nothing typed" hit | None -> None))
    (let k, n = slice in
     List.filteri (fun i _ -> i mod n = k) (targets fill))

let static (fill : Fill.t) = styles fill.layout @ partial fill.layout
let check (fill : Fill.t) = styles fill.layout @ partial fill.layout @ wrong_input fill

(* ── Tests: each check's smallest triggering case and the nearest that stays quiet ── *)

let%fixture book ?(dataset = "empty") src =
  match Workbook.read src with
  | Ok (w, _) ->
      let ed, ps = L.make ~now:46000 w (List.hd w.editions) in
      assert (ps = []);
      fst (Fill.fill ed w dataset)
  | Error _ -> failwith "fixture"

let%fixture wb sheets =
  {|{"editions":[{"key":"en","language":"en","currency":"USD"}],"sheets":[|} ^ sheets ^ "]}"

let%fixture log rows =
  Printf.sprintf
    {|{"key":"log","name":"Log","kind":"table","rows":%d,"columns":[{"key":"amount","title":"Amount","type":"money"},{"key":"double","title":"Double","type":"money","formula":"=[.amount]*2"}],"seed":[{"amount":5},{"amount":7}]}|}
    rows

let%fixture messages f = List.map (fun x -> x.message) (check f)

let%test "an aggregate over part of a table column is an error; the whole column is not" =
  let report f =
    {|{"key":"r","name":"R","kind":"report","cells":[{"at":"B2","formula":"|} ^ f ^ {|"}]}|}
  in
  let part = messages (book (wb (log 10 ^ "," ^ report "=SUM(Log!$A$2:$A$5)"))) in
  List.exists (fun m -> Text.contains m "part of the column log.amount") part
  && messages (book (wb (log 10 ^ "," ^ report "=SUM([log.amount])"))) = []
  && messages (book (wb (log 10 ^ "," ^ report "=SUM(Log!$A$1:$A$11)"))) = []

let%test "a running total on the table's own sheet moves with its row and is exempt" =
  let run =
    {|{"key":"log","name":"Log","kind":"table","rows":5,"columns":[{"key":"amount","title":"Amount","type":"money"},{"key":"sum","title":"Sum","type":"money","formula":"=SUM($A$2:[.amount])"}]}|}
  in
  (* [.amount] cannot end a range in the parser; a relative end row is what a running window is. *)
  ignore run;
  let run =
    {|{"key":"log","name":"Log","kind":"table","rows":5,"columns":[{"key":"amount","title":"Amount","type":"money"},{"key":"sum","title":"Sum","type":"money","formula":"=SUM($A$2:A2)"}]}|}
  in
  messages (book (wb run)) = []

let%test "an input without the input style, a formula with it" =
  let form style f =
    Printf.sprintf
      {|{"key":"s","name":"S","kind":"form","cells":[{"name":"rate","label":"Rate","type":"number","value":1%s},{"name":"out","label":"Out","formula":"%s"}]}|}
      style f
  in
  let ms = messages (book (wb (form {|,"style":"output"|} "=[rate]*2"))) in
  List.exists (fun m -> Text.contains m "is an input styled output") ms
  && List.exists
       (fun m -> Text.contains m "styled input")
       (messages
          (book
             (wb
                {|{"key":"s","name":"S","kind":"form","cells":[{"name":"rate","label":"Rate","type":"number","value":1},{"name":"out","label":"Out","style":"input","formula":"=[rate]*2"}]}|})))
  && messages (book (wb (form "" "=IF(ISNUMBER([rate]),[rate],0)*2"))) = []

let%test "text in an input that reaches a report warns; a guarded input stays quiet" =
  let sheets guard =
    {|{"key":"s","name":"S","kind":"form","cells":[{"name":"rate","label":"Rate","type":"number","value":2}]},{"key":"r","name":"R","kind":"report","cells":[{"at":"B2","name":"total","formula":"|}
    ^ guard ^ {|"}]}|}
  in
  let hit = check (book (wb (sheets "=[rate]*10"))) in
  List.exists
    (fun f ->
      f.warning && Text.contains f.message "Text typed in S!C3 (rate) makes R!B2 show #VALUE!")
    hit
  && check (book (wb (sheets "=IF(ISNUMBER([rate]),[rate],0)*10"))) = []

let%test "an error that stays in its own table row is local" = check (book (wb (log 5))) = []
