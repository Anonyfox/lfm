module L = Layout

type finding = { path : string; message : string; fix : string }

let name_of sheet c r = sheet ^ "!" ^ Ast.cell_name c r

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
                    }
                else None
            | _ -> None)
          (areas n)))
    (formula_cells ed)

let check (fill : Fill.t) = styles fill.layout @ partial fill.layout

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
  List.exists (fun m -> Lfm_base.Text.contains m "part of the column log.amount") part
  && messages (book (wb (log 10 ^ "," ^ report "=SUM([log.amount])"))) = []
  && messages (book (wb (log 10 ^ "," ^ report "=SUM(Log!$A$1:$A$11)"))) = []

let%test "a running total on the table's own sheet moves with its row and is exempt" =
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
  List.exists (fun m -> Lfm_base.Text.contains m "is an input styled output") ms
  && List.exists
       (fun m -> Lfm_base.Text.contains m "styled input")
       (messages
          (book
             (wb
                {|{"key":"s","name":"S","kind":"form","cells":[{"name":"rate","label":"Rate","type":"number","value":1},{"name":"out","label":"Out","style":"input","formula":"=[rate]*2"}]}|})))
  && messages (book (wb (form "" "=IF(ISNUMBER([rate]),[rate],0)*2"))) = []

let%test "text typed into a numeric input is the writer's to refuse, not a finding here" =
  let sheets =
    {|{"key":"s","name":"S","kind":"form","cells":[{"name":"rate","label":"Rate","type":"number","value":2}]},{"key":"r","name":"R","kind":"report","cells":[{"at":"B2","name":"total","formula":"=[rate]*10"}]}|}
  in
  check (book (wb sheets)) = [] && check (book (wb (log 5))) = []
