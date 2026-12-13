module R = Lfm_native.Recalc

type file = { name : string; bytes : string; written : Xlsx.t }

let agree (ours : Value.t) (theirs : R.value) =
  match (ours, theirs) with
  | Number a, Number b ->
      (* Relative to the larger value, and absolute near zero: amounts that cancel (a balance, a
         difference of totals) keep their operands' rounding noise, so a 0 may come back as
         5.7e-14 from either engine. 1e-10 is far below anything a sheet shows. *)
      a = b || Float.abs (a -. b) <= Float.max 1e-10 (1e-12 *. Float.max (Float.abs a) (Float.abs b))
  | Text a, Text b -> a = b
  | Logical a, Logical b -> a = b
  | Error e, Error c -> Value.code e = c
  | (Number 0. | Text "" | Blank), Blank -> true
  | Blank, Number 0. -> true
  | _ -> false

let show_theirs : R.value -> string = function
  | Number f -> Value.general f
  | Text t -> Lfm_base.Text.quote t
  | Logical b -> if b then "TRUE" else "FALSE"
  | Error e -> e
  | Blank -> "an empty cell"

let show_ours : Value.t -> string = function
  | Text t -> Lfm_base.Text.quote t
  | v -> Value.to_string v

let second_opinion ~today files =
  if files = [] then []
  else
    (* Serial 25569 is 1 January 1970, Unix time 0. *)
    let now = (today - 25569) * 86400 in
    match R.run ~now (List.map (fun f -> f.bytes) files) with
    | Error why -> List.map (fun f -> (f.name, "The second engine did not run: " ^ why)) files
    | Ok answers ->
        List.concat
          (List.map2
             (fun f answer ->
               match answer with
               | Error why -> [ (f.name, "The second engine refuses the file: " ^ why) ]
               | Ok cells ->
                   let theirs = Hashtbl.create (List.length cells) in
                   List.iter
                     (fun (c : R.cell) -> Hashtbl.replace theirs (c.sheet, c.cell) c.value)
                     cells;
                   List.filter_map
                     (fun (c : Xlsx.formula_cell) ->
                       if c.volatile then None
                       else
                         match Hashtbl.find_opt theirs (c.sheet, c.cell) with
                         | None ->
                             Some
                               ( f.name,
                                 Printf.sprintf "%s!%s: the second engine computes nothing for =%s."
                                   c.sheet c.cell c.formula )
                         | Some v when agree c.value v -> None
                         | Some v ->
                             Some
                               ( f.name,
                                 Printf.sprintf
                                   "%s!%s: lfm computes %s, the second engine %s, for =%s." c.sheet
                                   c.cell (show_ours c.value) (show_theirs v) c.formula ))
                     f.written.formulas)
             files answers)

let schema files =
  List.concat_map
    (fun f ->
      match Lfm_native.Xsd.validate Xlsx f.written.parts with
      | Error why -> [ (f.name, "The schema validation did not run: " ^ why) ]
      | Ok outcomes ->
          List.concat_map
            (fun (part, outcome) ->
              match outcome with
              | Lfm_native.Xsd.Unchecked _ -> []
              | Checked problems ->
                  List.map
                    (fun (p : Lfm_native.problem) ->
                      (f.name, Printf.sprintf "%s line %d: %s" part p.line (String.trim p.message)))
                    problems)
            outcomes)
    files

let%test "agreement: relative 1e-12, absolute 1e-10 near zero, exact otherwise, a blank as 0" =
  agree (Number 1.) (Number (1. +. 1e-13))
  && agree (Number 5.7e-14) (Number 0.)
  && agree (Number (-3.2e-11)) (Number 1e-12)
  && (not (agree (Number 0.001) (Number 0.)))
  && (not (agree (Number 1.) (Number 1.000001)))
  && agree (Number 0.) Blank && agree (Text "") Blank
  && agree (Error Div0) (Error "#DIV/0!")
  && not (agree (Text "1") (Number 1.))

let%test
    "the number and date validations pass libxml2 and leave Formualizer's values as lfm's [budget \
     800ms: a recalculation, and the schemas compiled once]" =
  match
    Workbook.read
      {|{"editions":[{"key":"en","language":"en","currency":"USD"}],"sheets":[{"key":"s","name":"S","kind":"form","cells":[{"name":"rate","label":"Rate","type":"percent","value":0.2,"note":"Your rate."},{"name":"day","label":"Day","type":"date"}]},{"key":"log","name":"Log","kind":"table","rows":10,"columns":[{"key":"amount","title":"Amount","type":"money"},{"key":"net","title":"Net","type":"money","formula":"=[.amount]*(1-[rate])"}],"seed":[{"amount":5}]},{"key":"r","name":"R","kind":"report","cells":[{"at":"B2","formula":"=SUM([log.net])"}]}]}|}
  with
  | Ok (w, _) ->
      let ed, _ = Layout.make ~now:46000 w (List.hd w.editions) in
      let written =
        Xlsx.write ~created:"2026-10-19T00:00:00Z" (Xlsx.palette "")
          (fst (Fill.fill ed w Workbook.empty))
      in
      let f = { name = "v.xlsx"; bytes = Xlsx.zip written; written } in
      Lfm_base.Text.contains
        (List.assoc "xl/worksheets/sheet2.xml" written.parts)
        "type=\"decimal\""
      && schema [ f ] = []
      && second_opinion ~today:46000 [ f ] = []
  | Error _ -> false
