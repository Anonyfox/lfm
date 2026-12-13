let quote_sheet name =
  let plain =
    name <> ""
    && String.for_all
         (fun c ->
           c = '_' || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9'))
         name
    && not (name.[0] >= '0' && name.[0] <= '9')
  in
  (* A name that reads like a cell (AB1) must be quoted too. *)
  let cell_like =
    let n = String.length name in
    let l = ref 0 in
    while
      !l < n && ((name.[!l] >= 'A' && name.[!l] <= 'Z') || (name.[!l] >= 'a' && name.[!l] <= 'z'))
    do
      incr l
    done;
    !l >= 1 && !l <= 3 && !l < n
    && Ast.column_number (String.uppercase_ascii (String.sub name 0 !l)) <= Ast.max_cols
    && String.for_all (fun c -> c >= '0' && c <= '9') (String.sub name !l (n - !l))
    &&
    let row = String.sub name !l (n - !l) in
    String.length row <= 7
    && match int_of_string_opt row with Some r -> r >= 1 && r <= Ast.max_rows | None -> false
  in
  if plain && not cell_like then name
  else "'" ^ Lfm_base.Text.replace_all name ~sub:"'" ~by:"''" ^ "'"

let add_cell b ~row (c : Ast.cell) =
  if c.abs_col then Buffer.add_char b '$';
  Buffer.add_string b (Ast.column_name c.col);
  if c.abs_row then Buffer.add_char b '$';
  Buffer.add_string b (Ast.digits row)

(* The last sheet name quoted on this domain: a sheet's formulas name the same few sheets over
   and over, from the same strings. *)
let last_quoted = Domain.DLS.new_key (fun () -> ref ("", ""))

let add_sheet b = function
  | Some s ->
      let last = Domain.DLS.get last_quoted in
      let name, quoted = !last in
      (if name == s || String.equal name s then Buffer.add_string b quoted
       else
         let q = quote_sheet s in
         last := (s, q);
         Buffer.add_string b q);
      Buffer.add_char b '!'
  | None -> ()

(* The unary level: atoms, calls, and signs and percents over them. *)
let atomic : Ast.t -> bool = function Binary _ -> false | _ -> true

let formula ?(row = 0) n =
  let b = Buffer.create 64 in
  let rec write (n : Ast.t) parent =
    match n with
    | Num f -> Buffer.add_string b (Decimal.plain f)
    | Str s ->
        Buffer.add_char b '"';
        Buffer.add_string b (Lfm_base.Text.replace_all s ~sub:"\"" ~by:"\"\"");
        Buffer.add_char b '"'
    | Bool x -> Buffer.add_string b (if x then "TRUE" else "FALSE")
    | Err e -> Buffer.add_string b (Value.code e)
    | Ref { name = Some name; _ } ->
        (* The workbook defines it, so formulas read as words. *)
        Buffer.add_string b name
    | Ref r ->
        add_sheet b r.sheet;
        add_cell b ~row:(if r.here then row else r.cell.row) r.cell
    | Area a ->
        add_sheet b a.sheet;
        add_cell b ~row:a.first.row a.first;
        Buffer.add_char b ':';
        add_cell b ~row:a.last.row a.last
    | Unary (Percent, x) ->
        (* x% reads x at the primary level, then percents: a sign inside needs parentheses. *)
        paren (match x with Unary ((Neg | Plus), _) | Binary _ -> true | _ -> false) x;
        Buffer.add_char b '%'
    | Unary (op, x) ->
        Buffer.add_char b (if op = Neg then '-' else '+');
        paren (not (atomic x)) x
    | Binary (op, l, r) ->
        let p = Ast.precedence op in
        let open_ = p < parent in
        if open_ then Buffer.add_char b '(';
        (* Left-associative but ^, which is right-associative. *)
        let lp, rp = if op = Pow then (p + 1, p) else (p, p + 1) in
        write l lp;
        Buffer.add_string b (Ast.symbol op);
        write r rp;
        if open_ then Buffer.add_char b ')'
    | Call (f, args) ->
        Buffer.add_string b (Fn.prefix f);
        Buffer.add_string b (Fn.name f);
        Buffer.add_char b '(';
        Array.iteri
          (fun i a ->
            if i > 0 then Buffer.add_char b ',';
            match a with Some a -> write a 0 | None -> ())
          args;
        Buffer.add_char b ')'
  and paren needed x =
    if needed then (
      Buffer.add_char b '(';
      write x 0;
      Buffer.add_char b ')')
    else write x 6
  in
  write n 0;
  Buffer.contents b

let%fixture resolve = function
  | "Log.amount" ->
      Ok
        (Ast.Area
           {
             sheet = Some "Buchungen 2027";
             first = { col = 2; row = 2; abs_col = true; abs_row = true };
             last = { col = 2; row = 1001; abs_col = true; abs_row = true };
           })
  | ".amount" ->
      Ok
        (Ast.Ref
           {
             sheet = None;
             cell = { col = 2; row = 5; abs_col = false; abs_row = false };
             here = false;
             name = None;
           })
  | ".here" ->
      Ok
        (Ast.Ref
           {
             sheet = None;
             cell = { col = 3; row = 0; abs_col = false; abs_row = false };
             here = true;
             name = None;
           })
  | "income" ->
      Ok
        (Ast.Ref
           {
             sheet = Some "Setup";
             cell = { col = 2; row = 4; abs_col = true; abs_row = true };
             here = false;
             name = Some "income";
           })
  | x -> Error ("unknown " ^ x)

let%test "prints the stored syntax" =
  List.for_all
    (fun (src, want) ->
      match Parse.parse ~resolve src with Ok n -> formula ~row:7 n = want | Error _ -> false)
    [
      ( {|=SUMIFS([Log.amount],[Log.amount],"<0")|},
        {|SUMIFS('Buchungen 2027'!$B$2:$B$1001,'Buchungen 2027'!$B$2:$B$1001,"<0")|} );
      ({|=IFS([.amount]>0, "in", TRUE, "out")|}, {|_xlfn.IFS(B5>0,"in",TRUE,"out")|});
      ({|=maxifs(Log!A1:A3, Log!B1:B3, ">1")|}, {|_xlfn.MAXIFS(Log!A1:A3,Log!B1:B3,">1")|});
      ({|=(1+2)*3-(4-5)|}, {|(1+2)*3-(4-5)|});
      ({|="say ""hi"""|}, {|"say ""hi"""|});
      ({|=[income]-[.here]|}, {|income-C7|});
      ( {|=ISOWEEKNUM(1)+DAYS(2,1)+IFNA(1,2)+MINIFS(A1:A2,A1:A2,1)|},
        {|_xlfn.ISOWEEKNUM(1)+_xlfn.DAYS(2,1)+_xlfn.IFNA(1,2)+_xlfn.MINIFS(A1:A2,A1:A2,1)|} );
      ({|=1E+21+0.1|}, {|1000000000000000000000+0.1|});
      ({|=(2^3)^2|}, {|(2^3)^2|});
      ({|=2^3^2|}, {|2^3^2|});
      ({|=(-5)%|}, {|(-5)%|});
      ({|=-(1+2)|}, {|-(1+2)|});
      ({|=IF(A1,,1)|}, {|IF(A1,,1)|});
      ({|='AB1'!A1+'it''s'!B2+'1x'!C3+'R1'!A1|}, {|'AB1'!A1+'it''s'!B2+'1x'!C3+'R1'!A1|});
    ]

let%test "sheet names are quoted where a reference needs it" =
  quote_sheet "Log" = "Log"
  && quote_sheet "Mein Budget" = "'Mein Budget'"
  && quote_sheet "AB1" = "'AB1'"
  && quote_sheet "it's" = "'it''s'"
  && quote_sheet "" = "''"
  && quote_sheet "'" = "''''"
  && quote_sheet "Größe" = "'Größe'"
  && quote_sheet "XFD1048576" = "'XFD1048576'"
  && quote_sheet "XFE1" = "XFE1"
  && quote_sheet "A0" = "A0"
  && quote_sheet "A01" = "'A01'"
  && quote_sheet "Q4" = "'Q4'"
  && quote_sheet "Q" = "Q"
