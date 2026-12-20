type source = {
  cell : string -> int -> int -> Value.t;
  area : string -> int -> int -> int -> int -> Value.grid;
}

type ctx = {
  source : source;
  sheet : string;
  row : int;
  today : int;
  volatile : bool ref;
  unportable : string -> unit;
}

let read_area cell sheet c1 r1 c2 r2 =
  let w = c2 - c1 + 1 and h = r2 - r1 + 1 in
  let cells = Array.make (w * h) Value.Blank in
  for r = 0 to h - 1 do
    for c = 0 to w - 1 do
      cells.((r * w) + c) <-
        (match cell sheet (c1 + c) (r1 + r) with
        (* A cell whose formula yields a list is reported where it stands; read, it is an error. *)
        | Value.Array _ -> Value.Error Value
        | v -> v)
    done
  done;
  Value.grid ~rows:h ~cols:w cells

(* A function stops with its result: an argument's error, or its own. Caught where the call is
   evaluated, so nothing escapes [eval]. *)
exception Stop of Value.t

let stop e = raise (Stop (Value.Error e))

let join_hint =
  "joins TRUE or FALSE into text, which LibreOffice writes as 1 or 0; use IF(cond, \"yes\", \"no\")"

let compare_hint =
  "compares TRUE or FALSE with a number, which LibreOffice and Excel order differently; compare \
   with TRUE or use IF"

let dims : Value.t -> int * int = function Array g -> (g.rows, g.cols) | _ -> (1, 1)

let at (v : Value.t) i j =
  match v with
  | Array g -> Value.get g (if g.rows = 1 then 0 else i) (if g.cols = 1 then 0 else j)
  | v -> v

let map (v : Value.t) f : Value.t =
  match v with
  | Array g -> Array (Value.grid ~rows:g.rows ~cols:g.cols (Array.map f g.cells))
  | v -> f v

let flat : Value.t -> Value.t array = function Array g -> g.cells | v -> [| v |]

(* An argument as one value: a single-cell range is its cell, a larger one #VALUE!. *)
let scalar : Value.t -> Value.t = function
  | Array g -> if g.rows = 1 && g.cols = 1 then g.cells.(0) else Error Value
  | v -> v

(* A position or count from a number, clamped so huge arguments compare as out of range instead of
   overflowing. *)
let whole f =
  if Float.is_nan f then 0
  else int_of_float (Float.max (Float.min f 1099511627776.) (-1099511627776.))

let is_comparison : Ast.binary -> bool = function Eq | Ne | Lt | Gt | Le | Ge -> true | _ -> false

let check_portable c (op : Ast.binary) (l : Value.t) (r : Value.t) =
  let logical = function Value.Logical _ -> true | _ -> false in
  let number = function Value.Number _ -> true | _ -> false in
  if op = Concat && (logical l || logical r) then c.unportable join_hint
  else if is_comparison op && ((logical l && number r) || (logical r && number l)) then
    c.unportable compare_hint

let rec binary (op : Ast.binary) (l : Value.t) (r : Value.t) : Value.t =
  match (l, r) with
  | Array _, _ | _, Array _ ->
      let lr, lc = dims l and rr, rc = dims r in
      let rows = max lr rr and cols = max lc rc in
      if
        (lr <> rows && lr <> 1)
        || (rr <> rows && rr <> 1)
        || (lc <> cols && lc <> 1)
        || (rc <> cols && rc <> 1)
      then Error Value
      else if rows * cols > Value.max_cells then Error Num
      else
        Array
          (Value.grid ~rows ~cols
             (Array.init (rows * cols) (fun k ->
                  let i = k / cols and j = k mod cols in
                  binary op (at l i j) (at r i j))))
  | Error _, _ -> l
  | _, Error _ -> r
  | _ -> (
      match op with
      | Concat -> Value.text (Value.to_text l ^ Value.to_text r)
      | Eq | Ne | Lt | Gt | Le | Ge ->
          let c = Value.compare l r in
          Logical
            (match op with
            | Eq -> c = 0
            | Ne -> c <> 0
            | Lt -> c < 0
            | Gt -> c > 0
            | Le -> c <= 0
            | _ -> c >= 0)
      | Add | Sub | Mul | Div | Pow -> (
          match (Value.to_number l, Value.to_number r) with
          | Error e, _ | _, Error e -> Error e
          | Ok a, Ok b -> (
              match op with
              | Add -> Value.finite (a +. b)
              | Sub -> Value.finite (a -. b)
              | Mul -> Value.finite (a *. b)
              | Div -> if b = 0. then Error Div0 else Value.finite (a /. b)
              | _ -> Value.finite (a ** b))))

let sheet_of c = function Some s -> s | None -> c.sheet

let rec eval c (n : Ast.t) : Value.t =
  match n with
  | Num f -> Number f
  | Str s -> Text s
  | Bool b -> Logical b
  | Err e -> Error e
  | Ref r -> c.source.cell (sheet_of c r.sheet) r.cell.col (if r.here then c.row else r.cell.row)
  | Area a -> area c a
  | Unary (op, x) ->
      map (eval c x) (fun v ->
          match Value.to_number v with
          | Error e -> Error e
          | Ok f -> (
              match op with Neg -> Number (-.f) | Percent -> Number (f /. 100.) | Plus -> Number f))
  | Binary (op, l, r) ->
      let l = eval c l in
      let r = eval c r in
      check_portable c op l r;
      binary op l r
  | Call (f, args) -> ( try call c f args with Stop v -> v)

and area c (a : Ast.area) : Value.t =
  let r1 = min a.first.row a.last.row and r2 = max a.first.row a.last.row in
  let c1 = min a.first.col a.last.col and c2 = max a.first.col a.last.col in
  if (r2 - r1 + 1) * (c2 - c1 + 1) > Value.max_cells then Error Num
  else Array (c.source.area (sheet_of c a.sheet) c1 r1 c2 r2)

and arg c args i : Value.t =
  if i >= Array.length args then Blank else match args.(i) with None -> Blank | Some n -> eval c n

and num c args i =
  match Value.to_number (scalar (arg c args i)) with
  | Ok f -> if Float.is_finite f then f else stop Num
  | Error e -> stop e

(* An argument with whether Excel holds it as a reference: a cell or area, or IF, CHOOSE, IFS or
   INDEX handing one on. Aggregates read only the numbers of a reference, as of a range. *)
and eval_ref c (n : Ast.t) : Value.t * bool =
  match n with
  | Ref _ | Area _ -> (eval c n, true)
  | Call (((IF | CHOOSE | IFS) as f), args) -> (
      match try pick c f args with Stop v -> `Value v with
      | `Node n -> eval_ref c n
      | `Value v -> (v, false))
  | Call (INDEX, args) -> ( try index c args with Stop v -> (v, false))
  | _ -> (eval c n, false)

(* The argument IF, CHOOSE or IFS selects, or the value they give without one. *)
and pick c f args =
  let len = Array.length args in
  let slot i ~omitted = match args.(i) with Some n -> `Node n | None -> `Value omitted in
  let cond i = match Value.to_bool (scalar (arg c args i)) with Ok b -> b | Error e -> stop e in
  match (f : Fn.t) with
  | IF ->
      (* An omitted branch is 0: IF(TRUE,) is 0, IF(TRUE) is TRUE. *)
      if cond 0 then if len >= 2 then slot 1 ~omitted:(Value.Number 0.) else `Value (Logical true)
      else if len >= 3 then slot 2 ~omitted:(Value.Number 0.)
      else `Value (Logical false)
  | CHOOSE ->
      let k = whole (num c args 0) in
      if k < 1 || k >= len then `Value (Value.Error Value) else slot k ~omitted:Value.Blank
  | _ ->
      if len mod 2 <> 0 then `Value (Value.Error Value)
      else
        let rec go i =
          if i >= len then `Value (Value.Error Na)
          else if cond i then slot (i + 1) ~omitted:Value.Blank
          else go (i + 2)
        in
        go 0

and index c args =
  let a, is_ref = match args.(0) with Some n -> eval_ref c n | None -> (Blank, false) in
  let g =
    match a with
    | Array g -> g
    | Error _ -> raise (Stop a)
    | v -> Value.grid ~rows:1 ~cols:1 [| v |]
  in
  let r = num c args 1 in
  let given = Array.length args > 2 && args.(2) <> None in
  let col = if given then num c args 2 else 1. in
  (* A single row takes its one index as the position along it. *)
  let r, col = if g.rows = 1 && not given then (1., r) else (r, col) in
  let ri = whole r and ci = whole col in
  if ri < 0 || ci < 0 || ri > g.rows || ci > g.cols then stop Ref;
  (* 0 takes the whole column or row. *)
  let sub r0 rows c0 cols =
    if rows = 1 && cols = 1 then Value.get g r0 c0
    else
      Array
        (Value.grid ~rows ~cols
           (Array.init (rows * cols) (fun k -> Value.get g (r0 + (k / cols)) (c0 + (k mod cols)))))
  in
  let v =
    match (ri, ci) with
    | 0, 0 -> sub 0 g.rows 0 g.cols
    | 0, _ -> sub 0 g.rows (ci - 1) 1
    | _, 0 -> sub (ri - 1) 1 0 g.cols
    | _ -> Value.get g (ri - 1) (ci - 1)
  in
  (v, is_ref)

and call c (f : Fn.t) args : Value.t =
  let len = Array.length args in
  let present i = i < len && args.(i) <> None in
  let arg i = arg c args i and num i = num c args i in
  match f with
  | SUM | AVERAGE | MIN | MAX ->
      let sum = ref 0. and n = ref 0 and lo = ref Float.infinity and hi = ref Float.neg_infinity in
      let add x =
        sum := !sum +. x;
        incr n;
        if x < !lo then lo := x;
        if x > !hi then hi := x
      in
      numbers c args add;
      if f = SUM then Value.finite !sum
      else if f = AVERAGE then if !n = 0 then Error Div0 else Value.finite (!sum /. float !n)
      else if !n = 0 then Number 0.
      else Number (if f = MIN then !lo else !hi)
  | COUNT ->
      (* Numbers in references and arrays; numbers, logicals and numeric text given directly. *)
      let n = ref 0 in
      Array.iter
        (fun a ->
          let v, is_ref = match a with Some a -> eval_ref c a | None -> (Value.Blank, false) in
          match v with
          | Array g -> Array.iter (function Value.Number _ -> incr n | _ -> ()) g.cells
          | Number _ -> incr n
          | Logical _ when not is_ref -> incr n
          | Text s when (not is_ref) && Value.number_of_text s <> None -> incr n
          | _ -> ())
        args;
      Number (float !n)
  | COUNTA -> count c args (function Value.Blank -> false | _ -> true)
  | COUNTBLANK -> count c args (function Value.Blank | Text "" -> true | _ -> false)
  | SUMIF ->
      let r = flat (arg 0) in
      let values = if present 2 then flat (arg 2) else r in
      if Array.length values <> Array.length r then Error Value
      else
        let ok = Criteria.compile (scalar (arg 1)) in
        let kept = ref [] in
        Array.iteri (fun i x -> if ok x then kept := i :: !kept) r;
        finish `Sum values (List.rev !kept)
  | AVERAGEIF ->
      let r = flat (arg 0) in
      let values = if present 2 then flat (arg 2) else r in
      let ok = Criteria.compile (scalar (arg 1)) in
      let kept = ref [] in
      Array.iteri (fun i x -> if ok x && i < Array.length values then kept := i :: !kept) r;
      finish `Average values (List.rev !kept)
  | COUNTIF ->
      let ok = Criteria.compile (scalar (arg 1)) in
      let n = ref 0 in
      Array.iter (fun x -> if ok x then incr n) (flat (arg 0));
      Number (float !n)
  | SUMIFS -> ifs c args `Sum
  | COUNTIFS -> ifs c args `Count
  | AVERAGEIFS -> ifs c args `Average
  | MAXIFS -> ifs c args `Max
  | MINIFS -> ifs c args `Min
  | SUMPRODUCT ->
      let arrays = Array.init len arg in
      let rows, cols = dims arrays.(0) in
      if Array.exists (fun a -> dims a <> (rows, cols)) arrays then Error Value
      else
        let total = ref 0. in
        for i = 0 to rows - 1 do
          for j = 0 to cols - 1 do
            let p = ref 1. in
            Array.iter
              (fun a ->
                match at a i j with
                | Value.Error _ as e -> raise (Stop e)
                | Number f -> p := !p *. f
                (* Logical values and text count as 0 unless coerced, as with --. *)
                | _ -> p := 0.)
              arrays;
            total := !total +. !p
          done
        done;
        Value.finite !total
  | ROUND | ROUNDUP | ROUNDDOWN ->
      let x = num 0 in
      let d = num 1 in
      let mode : Decimal.mode = match f with ROUND -> Half_away | ROUNDUP -> Up | _ -> Down in
      Value.finite (Decimal.round mode x (whole d))
  | ABS -> Number (Float.abs (num 0))
  | INT -> Number (Float.floor (num 0))
  | SQRT ->
      let x = num 0 in
      if x < 0. then Error Num else Number (Float.sqrt x)
  | MOD ->
      let x = num 0 in
      let d = num 1 in
      if d = 0. then Error Div0 else Value.finite (x -. (d *. Float.floor (x /. d)))
  | POWER ->
      let a = arg 0 in
      binary Pow a (arg 1)
  | IF | CHOOSE | IFS -> ( match pick c f args with `Node n -> eval c n | `Value v -> v)
  | IFERROR | IFNA ->
      let v = arg 0 in
      let caught = match scalar v with Error e -> f = IFERROR || e = Na | _ -> false in
      if caught then arg 1 else v
  | AND | OR ->
      (* Text and blanks in references and arrays are skipped; with no value left, #VALUE!. *)
      let all = f = AND in
      let result = ref all and seen = ref false in
      let take (v : Value.t) ~skip_text =
        match v with
        | Blank -> ()
        | Text _ when skip_text -> ()
        | v -> (
            match Value.to_bool v with
            | Ok b ->
                seen := true;
                result := if all then !result && b else !result || b
            | Error e -> stop e)
      in
      Array.iter
        (fun a ->
          match a with
          | None -> ()
          | Some a -> (
              match eval_ref c a with
              | Array g, _ -> Array.iter (take ~skip_text:true) g.cells
              | v, is_ref -> take v ~skip_text:is_ref))
        args;
      if !seen then Logical !result else Error Value
  | NOT -> (
      match Value.to_bool (scalar (arg 0)) with Ok b -> Logical (not b) | Error e -> Error e)
  | INDEX -> fst (index c args)
  | MATCH ->
      let want = scalar (arg 0) in
      let list = flat (arg 1) in
      let mode = if present 2 then num 2 else 1. in
      position want list mode
  | VLOOKUP -> (
      let want = scalar (arg 0) in
      let table = arg 1 in
      let col = num 2 in
      let approx =
        if present 3 then match Value.to_bool (scalar (arg 3)) with Ok b -> b | Error e -> stop e
        else true
      in
      match table with
      | Array g -> (
          let ci = whole col in
          if ci < 1 || ci > g.cols then Error Ref
          else
            let first = Array.init g.rows (fun r -> Value.get g r 0) in
            match position want first (if approx then 1. else 0.) with
            | Number p -> Value.get g (int_of_float p - 1) (ci - 1)
            | e -> e)
      | _ -> Error Value)
  | ROWS -> Number (float (fst (dims (arg 0))))
  | ROW -> Number (float c.row)
  | DATE ->
      let y = whole (num 0) in
      let m = whole (num 1) in
      let d = whole (num 2) in
      if abs y > 10_000_000 || abs m > 120_000_000 || abs d > 4_000_000_000 then Error Num
      else
        let s = Serial.of_date y m d in
        (* Before March 1900 the apps disagree; after 9999 Excel has no date. *)
        if s < Serial.first || s > Serial.last then Error Num else Number (float s)
  | YEAR -> Number (float (Serial.to_date (date_arg c args 0)).year)
  | MONTH -> Number (float (Serial.to_date (date_arg c args 0)).month)
  | DAY -> Number (float (Serial.to_date (date_arg c args 0)).day)
  | ISOWEEKNUM -> Number (float (Serial.iso_week (date_arg c args 0)))
  | WEEKDAY -> (
      let s = date_arg c args 0 in
      let kind = if present 1 then whole (num 1) else 1 in
      let d = Serial.weekday s in
      match kind with
      | 1 -> Number (float (d + 1))
      | 2 -> Number (float (((d + 6) mod 7) + 1))
      | 3 -> Number (float ((d + 6) mod 7))
      | _ -> Error Num)
  | EOMONTH | EDATE ->
      let s = date_arg c args 0 in
      let months = whole (num 1) in
      let t = Serial.to_date s in
      let r =
        if f = EOMONTH then Serial.of_date t.year (t.month + months + 1) 1 - 1
        else
          let s1 = Serial.of_date t.year (t.month + months) 1 in
          let d1 = Serial.to_date s1 in
          s1 + min t.day (Serial.days_in_month d1.year d1.month) - 1
      in
      if r < 0 || r > Serial.last then Error Num else Number (float r)
  | DAYS ->
      let a = plain_date c args 0 in
      binary Sub a (plain_date c args 1)
  | TODAY ->
      c.volatile := true;
      Number (float c.today)
  | PMT ->
      let rate, n, pv, fv, typ = money c args in
      if n = 0. then Error Num
      else if rate = 0. then Value.finite (-.(pv +. fv) /. n)
      else
        let g = (1. +. rate) ** n in
        Value.finite (-.(rate *. Float.fma pv g fv) /. (Float.fma rate typ 1. *. (g -. 1.)))
  | FV ->
      let rate, n, payment, pv, typ = money c args in
      if rate = 0. then Value.finite (-.Float.fma payment n pv)
      else
        let g = (1. +. rate) ** n in
        Value.finite (-.Float.fma pv g (payment *. Float.fma rate typ 1. *. (g -. 1.) /. rate))
  | NPER ->
      let rate, payment, pv, fv, typ = money c args in
      if rate = 0. then if payment = 0. then Error Num else Value.finite (-.(pv +. fv) /. payment)
      else
        let k = Float.fma rate typ 1. in
        let num = Float.fma (-.fv) rate (payment *. k) in
        let den = Float.fma payment k (pv *. rate) in
        if not (num /. den > 0.) then Error Num
        else Value.finite (Float.log (num /. den) /. Float.log (1. +. rate))
  | LEN -> Number (float (Lfm_base.Utf8.length (text_arg c args 0)))
  | LOWER -> Text (Lfm_base.Utf8.lowercase (text_arg c args 0))
  | UPPER -> Text (upper (text_arg c args 0))
  | TRIM ->
      (* Excel's TRIM removes the space character (32) only: other white space stays. *)
      let s = text_arg c args 0 in
      Text (String.concat " " (List.filter (fun w -> w <> "") (String.split_on_char ' ' s)))
  | LEFT | RIGHT ->
      let s = text_arg c args 0 in
      let n = if present 1 then num 1 else 1. in
      if n < 0. then Error Value
      else
        let l = Lfm_base.Utf8.length s in
        let k = min (whole n) l in
        Text (if f = LEFT then Lfm_base.Utf8.sub s 0 k else Lfm_base.Utf8.sub s (l - k) l)
  | MID ->
      let s = text_arg c args 0 in
      let start = num 1 in
      let n = num 2 in
      if start < 1. || n < 0. then Error Value
      else
        let l = Lfm_base.Utf8.length s in
        let s0 = min (whole start - 1) l in
        Text (Lfm_base.Utf8.sub s s0 (min (s0 + whole n) l))
  | REPT ->
      let s = text_arg c args 0 in
      let n = num 1 in
      if n < 0. then Error Value
      else if s = "" then Text ""
      else if float (Lfm_base.Utf8.length s) *. n > float Value.max_text then Error Value
      else
        let k = whole n in
        let b = Buffer.create (String.length s * k) in
        for _ = 1 to k do
          Buffer.add_string b s
        done;
        Text (Buffer.contents b)
  | CONCATENATE ->
      let b = Buffer.create 64 in
      for i = 0 to len - 1 do
        match scalar (arg i) with
        | Error _ as e -> raise (Stop e)
        | v ->
            if match v with Logical _ -> true | _ -> false then c.unportable join_hint;
            Buffer.add_string b (Value.to_text v);
            if Buffer.length b > 4 * Value.max_text then stop Value
      done;
      Value.text (Buffer.contents b)
  | SUBSTITUTE ->
      let s = text_arg c args 0 in
      let old = text_arg c args 1 in
      let by = text_arg c args 2 in
      if old = "" then Text s
      else
        let grow = Lfm_base.Utf8.length by - Lfm_base.Utf8.length old in
        if grow > 0 && Lfm_base.Utf8.length s + (occurrences s old * grow) > Value.max_text then
          Error Value
        else Value.text (Lfm_base.Text.replace_all s ~sub:old ~by)
  | SEARCH | FIND -> (
      let needle = scalar (arg 0) in
      let hay = scalar (arg 1) in
      (match (needle, hay) with (Error _ as e), _ | _, (Error _ as e) -> raise (Stop e) | _ -> ());
      let start = if present 2 then num 2 else 1. in
      let h = Value.to_text hay and n = Value.to_text needle in
      let hl = Lfm_base.Utf8.length h in
      if start < 1. || whole start > hl + 1 then Error Value
      else
        let start = whole start in
        let rest = Lfm_base.Utf8.sub h (start - 1) hl in
        let found =
          if f = SEARCH then Wildcard.search (Wildcard.compile n) rest
          else
            Option.map
              (fun i -> Lfm_base.Utf8.length (String.sub rest 0 i))
              (Lfm_base.Text.find rest n)
        in
        match found with Some i -> Number (float (i + start)) | None -> Error Value)
  | ISBLANK -> Logical (scalar (arg 0) = Blank)
  | ISNUMBER -> Logical (match scalar (arg 0) with Number _ -> true | _ -> false)
  | ISTEXT -> Logical (match scalar (arg 0) with Text _ -> true | _ -> false)
  | ISERROR -> Logical (match scalar (arg 0) with Error _ -> true | _ -> false)
  | NA -> Error Na

(* The numbers SUM and its kin take: only numbers from references and arrays, their blanks, text
   and logicals skipped; a value given directly converts as arithmetic does. Any error is the
   result. *)
and numbers c args add =
  Array.iter
    (fun a ->
      let v, is_ref = match a with Some a -> eval_ref c a | None -> (Value.Blank, false) in
      match v with
      | Array g ->
          Array.iter
            (function Value.Error _ as e -> raise (Stop e) | Number f -> add f | _ -> ())
            g.cells
      | Error _ -> raise (Stop v)
      | Number f -> add f
      | _ when is_ref -> ()
      | v -> ( match Value.to_number v with Ok f -> add f | Error e -> stop e))
    args

and count c args pred =
  let n = ref 0 in
  for i = 0 to Array.length args - 1 do
    Array.iter (fun v -> if pred v then incr n) (flat (arg c args i))
  done;
  Number (float !n)

(* SUMIFS, COUNTIFS, AVERAGEIFS, MAXIFS and MINIFS: every criteria range has the size of the value
   range. One exact text criterion over an area picks the rows from the area's text index; the
   other criteria test only those rows. *)
and ifs c args mode =
  let len = Array.length args in
  let start = if mode = `Count then 0 else 1 in
  let values = if mode = `Count then [||] else flat (arg c args 0) in
  if (len - start) mod 2 <> 0 then Error Value
  else
    let n = ref (Array.length values) in
    let tests = ref [] and rows = ref None in
    let i = ref start in
    while !i + 1 < len do
      let rv = arg c args !i in
      let r = flat rv in
      if !i = start && mode = `Count then n := Array.length r;
      if Array.length r <> !n then stop Value;
      let cv = scalar (arg c args (!i + 1)) in
      (match (Criteria.text_key cv, rv, !rows) with
      | Some key, Array g, None -> rows := Some (Value.positions g key)
      | _ -> tests := (r, Criteria.compile cv) :: !tests);
      i := !i + 2
    done;
    let tests = List.rev !tests in
    let passes j = List.for_all (fun (r, ok) -> ok r.(j)) tests in
    let kept =
      match !rows with
      | Some rows -> List.filter passes (Array.to_list rows)
      | None -> List.filter passes (List.init !n Fun.id)
    in
    finish mode values kept

(* The values at the kept positions, aggregated; the first error among them is the result. *)
and finish mode values kept =
  match mode with
  | `Count -> Number (float (List.length kept))
  | _ ->
      let sum = ref 0. and n = ref 0 and lo = ref Float.infinity and hi = ref Float.neg_infinity in
      List.iter
        (fun j ->
          match values.(j) with
          | Value.Error _ as e -> raise (Stop e)
          | Number x ->
              sum := !sum +. x;
              incr n;
              if x < !lo then lo := x;
              if x > !hi then hi := x
          | _ -> ())
        kept;
      if mode = `Sum then Value.finite !sum
      else if mode = `Average then if !n = 0 then Error Div0 else Value.finite (!sum /. float !n)
      else if !n = 0 then Number 0.
      else Number (if mode = `Max then !hi else !lo)

(* MATCH: 0 finds the first equal value (text case-insensitively, with wildcards); 1 the last value
   at most [want] in an ascending list, -1 the last at least it in a descending one. *)
and position (want : Value.t) list mode : Value.t =
  let same_kind (a : Value.t) (b : Value.t) =
    match (a, b) with
    | Number _, (Number _ | Logical _) | Text _, Text _ | Logical _, Logical _ -> true
    | Blank, Blank | Error _, Error _ -> true
    | _ -> false
  in
  let found i = Value.Number (float (i + 1)) in
  match want with
  | Error _ -> want
  | _ when mode = 0. ->
      let ok : Value.t -> bool =
        match want with
        | Text s when Wildcard.has_wildcards s -> (
            let p = Wildcard.compile s in
            fun x -> match x with Text t -> Wildcard.matches p t | _ -> false)
        | Text s -> (
            let key = Value.fold s in
            fun x -> match x with Text t -> Value.fold t = key | _ -> false)
        | _ -> fun x -> x <> Blank && Value.compare x want = 0
      in
      let rec go i =
        if i >= Array.length list then Value.Error Na
        else if ok list.(i) then found i
        else go (i + 1)
      in
      go 0
  | _ ->
      let before = if mode > 0. then fun c -> c <= 0 else fun c -> c >= 0 in
      let best = ref (-1) in
      (try
         Array.iteri
           (fun i x ->
             if x <> Value.Blank then
               if before (Value.compare x want) && same_kind x want then best := i
               else if same_kind x want then raise Exit)
           list
       with Exit -> ());
      if !best >= 0 then found !best else Error Na

(* A date argument: text dates read differently in every locale, so text is #VALUE!; a serial
   before 0 or after 9999 is #NUM!, as in Excel. *)
and date_arg c args i =
  match scalar (arg c args i) with
  | Text _ -> stop Value
  | v -> (
      match Value.to_number v with
      | Error e -> stop e
      | Ok f ->
          if not (f >= 0. && f < float (Serial.last + 1)) then stop Num
          else int_of_float (Float.floor f))

and plain_date c args i = match scalar (arg c args i) with Text _ -> Value.Error Value | v -> v

(* (rate, n, value, [future], [type]) style arguments; an omitted one is 0. *)
and money c args =
  let get i = if i < Array.length args && args.(i) <> None then num c args i else 0. in
  let a = get 0 in
  let b = get 1 in
  let d = get 2 in
  let e = get 3 in
  (a, b, d, e, get 4)

and text_arg c args i =
  match scalar (arg c args i) with Error _ as e -> raise (Stop e) | v -> Value.to_text v

(* Upper case letter by letter: ß has no capital of one letter and stays, as in Excel. *)
and upper s =
  if String.for_all (fun ch -> Char.code ch < 0x80) s then String.uppercase_ascii s
  else
    let b = Buffer.create (String.length s) in
    let i = ref 0 in
    while !i < String.length s do
      let cp, l = Lfm_base.Utf8.decode s !i in
      let ch = String.sub s !i l in
      Buffer.add_string b (if cp = 0xDF then ch else Lfm_base.Utf8.uppercase ch);
      i := !i + l
    done;
    Buffer.contents b

and occurrences s sub =
  let rec go from k =
    match Lfm_base.Text.find ~from s sub with
    | Some i -> go (i + String.length sub) (k + 1)
    | None -> k
  in
  go 0 0

let result : Value.t -> Value.t = function
  | Blank -> Number 0.
  | Number f when not (Float.is_finite f) -> Error Num
  | v -> v

let formula c n = result (eval c n)

(* A test workbook: Go's grid, cells by "Sheet!A1". *)
let%fixture grid () =
  let g = Hashtbl.create 64 in
  let set k v = Hashtbl.replace g k v in
  let cats = [| "Food"; "Rent"; "Food"; "Fun"; "food"; "" |] in
  let amounts = [| -12.5; -800.; -30.25; -20.; -5.; 1500. |] in
  Array.iteri
    (fun i cat ->
      if cat <> "" then set (Printf.sprintf "Log!A%d" (i + 2)) (Value.Text cat);
      set (Printf.sprintf "Log!B%d" (i + 2)) (Value.Number amounts.(i));
      set
        (Printf.sprintf "Log!C%d" (i + 2))
        (Value.Number (float (Serial.of_date 2026 (9 + (i mod 2)) (3 + i)))))
    cats;
  set "Log!D2" (Text "12");
  set "Log!E2" (Text "Äpfel");
  set "Log!E3" (Text "ÄPFEL");
  set "Log!E4" (Text "Apfel");
  (* For the fixes: text that reads as a number, a negative number beside a blank, a logical, an
     error, text with a tab. *)
  set "Fix!A1" (Text "3");
  set "Fix!B1" (Number (-5.));
  set "Fix!C1" (Logical true);
  set "Fix!D1" (Error Na);
  set "Fix!E1" (Text "a\tb");
  set "Fix!A2" (Number 4.);
  set "Fix!A4" (Number 8.);
  set "Fix!B2" (Number 10.);
  set "Fix!B3" (Number 20.);
  set "Fix!B4" (Number 30.);
  set "Fix!C2" (Number 1.);
  set "Fix!C3" (Text "x");
  set "Fix!C4" (Number 3.);
  g

(* Cells by "Sheet!A1"; an area is read from the few cells there are, so a test over the whole
   grid costs what allocating it does. *)
let%fixture source g =
  let cell sheet col row =
    Option.value (Hashtbl.find_opt g (sheet ^ "!" ^ Ast.cell_name col row)) ~default:Value.Blank
  in
  let area sheet c1 r1 c2 r2 =
    let w = c2 - c1 + 1 in
    let cells = Array.make (w * (r2 - r1 + 1)) Value.Blank in
    Hashtbl.iter
      (fun k v ->
        match String.split_on_char '!' k with
        | [ s; a ] when s = sheet -> (
            match Parse.reference a with
            | Some { cell = { col; row; _ }; _ }
              when col >= c1 && col <= c2 && row >= r1 && row <= r2 ->
                cells.(((row - r1) * w) + (col - c1)) <- v
            | _ -> ())
        | _ -> ())
      g;
    Value.grid ~rows:(r2 - r1 + 1) ~cols:w cells
  in
  { cell; area }

let%fixture run ?(sheet = "Log") ?(unportable = ignore) g src =
  match Parse.parse src with
  | Error e -> "parse error: " ^ e
  | Ok n ->
      let c =
        {
          source = source g;
          sheet;
          row = 3;
          today = Serial.of_date 2026 10 19;
          volatile = ref false;
          unportable;
        }
      in
      Value.to_string (formula c n)

let%fixture failures ?sheet cases =
  let g = grid () in
  List.filter_map
    (fun (src, want) ->
      let got = run ?sheet g src in
      if got = want then None else Some (Printf.sprintf "%s = %s, want %s" src got want))
    cases

(* Go lfm's table, every value checked against Excel. *)
let%fixture like_the_apps =
  [
    ({|=SUM(Log!B2:B7)|}, "632.25");
    ({|=SUMIFS(B2:B7,A2:A7,"Food")|}, "-47.75");
    ({|=SUMIF(A2:A7,"F*",B2:B7)|}, "-67.75");
    ({|=SUMIFS(B2:B7,B2:B7,"<0",A2:A7,"<>Rent")|}, "-67.75");
    ({|=COUNTIFS(B2:B7,">=-20",B2:B7,"<0")|}, "3");
    ({|=COUNTIF(A2:A7,"")|}, "1");
    ({|=COUNTIFS(A2:A7,"")&COUNTIFS(A2:A7,"=")&COUNTIFS(A2:A7,"=FOOD")|}, "113");
    ({|=SUMIFS(B2:B7,A2:A7,"food",B2:B7,"<-10")|}, "-42.75");
    ({|=COUNTIFS(E2:E7,"äpfel")&COUNTIFS(E2:E7,"ÄPF?L")&COUNTIFS(E2:E7,"<>äpfel")|}, "224");
    ({|=COUNTIFS(A2:A7,">E")&COUNTIFS(B2:B7,"-800")&COUNTIFS(D2:D7,"12")|}, "510");
    ({|=COUNTIF(A2:A7,"<>")|}, "5");
    ({|=AVERAGEIFS(B2:B7,A2:A7,"Food")|}, "-15.9166666666667");
    ({|=SUMPRODUCT((A2:A7="Food")*B2:B7)|}, "-47.75");
    ({|=SUMPRODUCT(--(B2:B7<0))|}, "5");
    ({|=ROUND(2.5,0)&" "&ROUND(-2.5,0)&" "&ROUND(1.005,2)|}, "3 -3 1.01");
    ({|=ROUNDUP(1.21,1)+ROUNDDOWN(-1.29,1)|}, "0.1");
    ({|=INDEX(A2:B7,2,2)|}, "-800");
    ({|=MATCH("rent",A2:A7,0)|}, "2");
    ({|=VLOOKUP("Fun",A2:B7,2,FALSE)|}, "-20");
    ({|=IFERROR(1/0,"none")|}, "none");
    (* Text that reads as a number compares as text: "12">10 is TRUE. *)
    ({|=IF(D2>10,"big","small")|}, "big");
    ({|=YEAR(C2)*100+MONTH(C2)|}, "202609");
    ({|=EOMONTH(DATE(2028,1,31),1)-DATE(2028,2,1)|}, "28");
    ({|=EDATE(DATE(2026,1,31),1)|}, "46081");
    ({|=DATE(2026,13,1)|}, "46388");
    ({|=WEEKDAY(DATE(2026,10,19),2)|}, "1");
    ({|=ISOWEEKNUM(DATE(2027,1,1))|}, "53");
    ({|=TODAY()|}, "46314");
    ({|=ROUND(PMT(0.05/12,36,10000),2)|}, "-299.71");
    ({|=ROUND(NPER(0.01,-200,5000),2)|}, "28.91");
    ({|=ROUND(FV(0.04/12,120,-100),2)|}, "14724.98");
    ({|=LEFT("Budget",3)&MID("Budget",4,2)&RIGHT("Budget")|}, "Budget");
    ({|=REPT("█",3)&LEN("Größe")|}, "███5");
    ({|=SEARCH("ö?e","Größe")&SEARCH("~?","a?b")|}, "32");
    ({|=SEARCH("ge*","Budget")|}, "4");
    ({|=MAXIFS(B2:B7,A2:A7,"Food")+MINIFS(B2:B7,A2:A7,"Food")|}, "-35.25");
    ({|=IFS(B2>0,"in",B2<0,"out")|}, "out");
    ({|=AND(TRUE,B2<0)&OR(FALSE,B3>0)&NOT(B2>0)|}, "TRUEFALSETRUE");
    ({|=COUNTA(A2:A7)&"/"&COUNTBLANK(A2:A7)&"/"&COUNT(A2:B7)|}, "5/1/6");
    ({|=MOD(-3,5)|}, "2");
    ({|=2^3^2|}, "512");
    ({|=-2^2|}, "4");
    ({|=10%*50|}, "5");
    ({|=1/0|}, "#DIV/0!");
    ({|=SUM(B2,"x")|}, "#VALUE!");
    ({|=MATCH("nope",A2:A7,0)|}, "#N/A");
    ({|=SUM(A1:XFD1048576)|}, "#NUM!");
    ({|=LEN(REPT("ab",20000))|}, "#VALUE!");
    ({|=LEN(SUBSTITUTE(REPT("a",30000),"a","bb"))|}, "#VALUE!");
    ({|=MID("abc",2,1E+300)|}, "bc");
    ({|="inf"*1|}, "#VALUE!");
    ({|=1E+308*10-1E+308*10|}, "#NUM!");
    ({|=YEAR(DATE(2300,1,1))|}, "2300");
    (* The rest of the functions, from Microsoft's documented examples. *)
    ({|=ABS(-4)&INT(-8.9)&SQRT(16)&POWER(5,2)|}, "4-9425");
    ({|=SQRT(-1)|}, "#NUM!");
    ({|=IFNA(MATCH("x",A2:A7,0),"none")|}, "none");
    ({|=IFNA(1/0,0)|}, "#DIV/0!");
    ({|=CHOOSE(2,"a","b","c")|}, "b");
    ({|=ROWS(A2:B7)&ROW()|}, "63");
    ({|=DAY(DATE(2026,2,30))&"."&MONTH(DATE(2026,2,30))|}, "2.3");
    ({|=WEEKDAY(DATE(2026,10,18))&WEEKDAY(DATE(2026,10,18),3)|}, "16");
    ({|=WEEKDAY(1,4)|}, "#NUM!");
    ({|=DAYS(DATE(2026,3,15),DATE(2026,2,1))|}, "42");
    ({|=EOMONTH(DATE(2026,1,15),-1)|}, "46022");
    ({|=LOWER("ÄBC")&UPPER("straße")|}, "äbcSTRAßE");
    ({|=CONCATENATE("a",1,"b")&SUBSTITUTE("a-b-c","-","+")|}, "a1ba+b+c");
    ({|=FIND("b","abcb")&FIND("B","abcb",1)|}, "#VALUE!");
    ({|=FIND("b","abcb",3)|}, "4");
    ({|=ISBLANK(A7)&ISNUMBER(B2)&ISTEXT(A2)&ISERROR(NA())|}, "TRUETRUETRUETRUE");
    ( {|=AVERAGEIF(A2:A7,"Food",B2:B7)&"/"&AVERAGE(B2:B3)&"/"&MIN(B2:B7)&"/"&MAX(B2:B7)|},
      "-15.9166666666667/-406.25/-800/1500" );
    ({|=VLOOKUP(-25,B2:C7,1)|}, "#N/A");
    ({|=MATCH(5,{B2},1)|}, "parse error: unexpected character \"{\"");
  ]

let%test "computes like the apps" =
  match failures like_the_apps with
  | [] -> true
  | l ->
      List.iter prerr_endline l;
      false

(* Where Go lfm differed from Excel: each expectation is Excel's documented behaviour. *)
let%fixture excel_fixes =
  [
    (* Aggregates read only numbers from references, a single cell's too; values given directly
       convert ("Arguments that are error values or text that cannot be translated into numbers
       cause errors", support.microsoft.com, SUM function). *)
    ({|=SUM("3",1)|}, "4");
    ({|=SUM(A1)|}, "0");
    ({|=SUM(A1,A2)|}, "4");
    ({|=SUM(C1)&"/"&SUM(TRUE,1)|}, "0/2");
    ({|=MAX(A9,B1)|}, "-5");
    ({|=MIN(A9,B2)|}, "10");
    ({|=AVERAGE(A2:A4)|}, "6");
    ({|=AVERAGE(A1,A2)|}, "4");
    ({|=AVERAGE(A9)|}, "#DIV/0!");
    ({|=SUM(D1)|}, "#N/A");
    ({|=SUM("x")|}, "#VALUE!");
    ({|=COUNT("1",TRUE,A1,C1,B1)|}, "3");
    ({|=MAX(C2:C4)|}, "3");
    (* IF, CHOOSE and INDEX hand a reference on: still only its numbers count. *)
    ({|=SUM(IF(TRUE,A1))&"/"&SUM(IF(TRUE,"3"))|}, "0/3");
    ({|=SUM(INDEX(A1:A2,1))&"/"&SUM(CHOOSE(1,A1))|}, "0/0");
    (* A formula landing on an empty cell is 0. *)
    ({|=A9|}, "0");
    ({|=INDEX(A1:A4,3)|}, "0");
    ({|=IF(TRUE,A9)|}, "0");
    ({|=""&A9|}, "");
    ({|=ISBLANK(A9)|}, "TRUE");
    (* An omitted IF branch is 0 ("If value_if_true is omitted ... IF returns 0"). *)
    ({|=IF(TRUE,)|}, "0");
    ({|=IF(FALSE,1,)|}, "0");
    ({|=IF(TRUE,)&"x"|}, "0x");
    ({|=IF(FALSE,1)|}, "FALSE");
    ({|=IF(TRUE)|}, "TRUE");
    (* INDEX with row or column 0 takes the whole column or row. *)
    ({|=SUM(INDEX(A2:B4,0,2))|}, "60");
    ({|=SUM(INDEX(A2:B4,2,0))|}, "20");
    ({|=SUM(INDEX(B2:B4,0))|}, "60");
    ({|=SUM(INDEX(B2:B4,0,0))|}, "60");
    ({|=INDEX(B2:B4,0,0)|}, "{array}");
    ({|=INDEX(B2:B4,4)|}, "#REF!");
    (* ROUND, ROUNDUP and ROUNDDOWN: Microsoft's examples, on the decimal the number shows. *)
    ( {|=ROUND(2.15,1)&" "&ROUND(2.149,1)&" "&ROUND(-1.475,2)&" "&ROUND(21.5,-1)|},
      "2.2 2.1 -1.48 20" );
    ({|=ROUND(626.3,-3)&" "&ROUND(1.98,-1)&" "&ROUND(-50.55,-2)|}, "1000 0 -100");
    ({|=ROUND(2.675,2)&" "&ROUND(-2.5,0)|}, "2.68 -3");
    ({|=ROUNDUP(3.2,0)&" "&ROUNDUP(76.9,0)&" "&ROUNDUP(3.14159,3)|}, "4 77 3.142");
    ({|=ROUNDUP(-3.14159,1)&" "&ROUNDUP(31415.92654,-2)|}, "-3.2 31500");
    ({|=ROUNDDOWN(3.2,0)&" "&ROUNDDOWN(76.9,0)&" "&ROUNDDOWN(3.14159,3)|}, "3 76 3.141");
    ({|=ROUNDDOWN(-3.14159,1)&" "&ROUNDDOWN(31415.92654,-2)&" "&ROUNDDOWN(-3.7,0)|}, "-3.1 31400 -3");
    (* Go's epsilons moved these. *)
    ({|=ROUNDUP(1.0000000001,0)&" "&ROUNDDOWN(0.9999999999,0)|}, "2 0");
    (* AND and OR skip text and blanks in references; with no logical value left, #VALUE!. *)
    ({|=AND(A5:A9)|}, "#VALUE!");
    ({|=AND(TRUE,A1)|}, "TRUE");
    ({|=OR(C3,FALSE)|}, "FALSE");
    ({|=AND(C2:C4)|}, "TRUE");
    (* TRIM removes the space character only. *)
    ({|=TRIM("  a   b  ")|}, "a b");
    ({|=LEN(TRIM(E1))|}, "3");
    (* MATCH's exact mode takes wildcards, not criteria operators. *)
    ({|=MATCH("=x",C2:C4,0)|}, "#N/A");
    ({|=MATCH("X",C2:C4,0)&MATCH("?",C2:C4,0)|}, "22");
    (* Dates after 9999 and serials before 0 are #NUM!. *)
    ({|=DATE(10000,1,1)|}, "#NUM!");
    ({|=YEAR(-1)|}, "#NUM!");
    ({|=DATE(1900,2,28)|}, "#NUM!");
  ]

let%test "where Go differed, computes as Excel" =
  match failures ~sheet:"Fix" excel_fixes with
  | [] -> true
  | l ->
      List.iter prerr_endline l;
      false

let%test "every function but TODAY has a pinned result" =
  let rec calls (n : Ast.t) =
    match n with
    | Call (f, args) ->
        f :: List.concat_map (function Some a -> calls a | None -> []) (Array.to_list args)
    | Unary (_, x) -> calls x
    | Binary (_, l, r) -> calls l @ calls r
    | _ -> []
  in
  let used =
    List.concat_map
      (fun (src, _) -> match Parse.parse src with Ok n -> calls n | Error _ -> [])
      (like_the_apps @ excel_fixes)
  in
  match List.filter (fun f -> f <> Fn.TODAY && not (List.mem f used)) Fn.all with
  | [] -> true
  | l ->
      prerr_endline ("not exercised: " ^ String.concat ", " (List.map Fn.name l));
      false

let%test "what the apps compute differently is reported, with the fix" =
  let g = grid () in
  let said = ref [] in
  let unportable s = said := s :: !said in
  ignore (run ~unportable g {|=TRUE&"x"|});
  ignore (run ~unportable g {|=CONCATENATE(FALSE)|});
  ignore (run ~unportable g {|=TRUE=1|});
  ignore (run ~unportable g {|="a"&1|});
  List.rev !said = [ join_hint; join_hint; compare_hint ]

let%test "TODAY marks the formula volatile" =
  let g = grid () in
  let flag = ref false in
  let c =
    {
      source = source g;
      sheet = "Log";
      row = 1;
      today = 46314;
      volatile = flag;
      unportable = ignore;
    }
  in
  let n = Result.get_ok (Parse.parse "=1+1") and t = Result.get_ok (Parse.parse "=TODAY()+1") in
  formula c n = Number 2. && (not !flag) && formula c t = Number 46315. && !flag

(* Go lfm's fuzz seeds, and the inputs its fuzzing found. *)
let%fixture corpus =
  [
    {|=SUM(Log!B2:B7)|};
    {|=SUMIFS(B2:B7,A2:A7,"Food")|};
    {|=SUMPRODUCT((A2:A7="Food")*B2:B7)|};
    {|=INDEX(A2:B7,2,2)|};
    {|=VLOOKUP("Fun",A2:B7,2,FALSE)|};
    {|=IFERROR(1/0,"none")|};
    {|=2^3^2|};
    {|=-2^2|};
    {|=10%*50|};
    {|=EOMONTH(DATE(2028,1,31),1)-DATE(2028,2,1)|};
    {|=ROUND(PMT(0.05/12,36,10000),2)|};
    {|=REPT("█",3)&LEN("Größe")|};
    {|=SEARCH("ö?e","Größe")&SEARCH("~?","a?b")|};
    {|=IFS(B2>0,"in",B2<0,"out")|};
    {|='a''b'!$A$1:B$2|};
    {|=MID("abc",2,)|};
    {|=CHOOSE(2,A1,B1)|};
    {|=MATCH("rent",A2:A7,0)|};
    {|=#N/A|};
    {|="say ""hi"""|};
    {|=SUBSTITUTE("aa","a","bb")|};
    {|=SUM(A1:XFD1048576)|};
    {|=SUMPRODUCT(A1:XFD1*A1:A1048576)|};
    {|=SUBSTITUTE(REPT("a",30000),"a","bb")|};
    {|=MID("abc",1,1E+300)|};
    {|=CHOOSE(1E+300,1)|};
    {|="inf"*1|};
    {|=YEAR(DATE(2300,1,1))|};
    {|''''!A1|};
    {|REPT("0","200000000000000")|};
  ]

(* Formulas grown from the grammar, with every function at its arity, and soups of formula pieces,
   so generated inputs reach the paths random bytes never do; areas stay small, as the corpus covers
   the huge ones once. *)
let%fixture formula_gen () =
  let open Fennec_hunt_prop.Gen in
  let atoms =
    [ "A1"; "B2:B7"; "A2:B7"; "$C$3"; "Log!A2:A7"; "'x y'!B1"; "E2:E4"; "D2"; "A9"; "C2:C7" ]
    @ [ "1"; "0"; "2.5"; "1E+300"; "\"Food\""; "\"F*\""; "\">=-20\""; "\"\""; "TRUE"; "FALSE" ]
    @ [ "#N/A"; "#DIV/0!"; "\"\"\"\""; "30000"; "1E+15"; "-0.5"; "46314"; "\"12\"" ]
  in
  let ops = [ "+"; "-"; "*"; "/"; "^"; "&"; "="; "<>"; "<"; ">="; "<="; ">" ] in
  let expr =
    fix
      (fun self d ->
        if d = 0 then oneof_list atoms
        else
          let sub = self (d - 1) in
          oneof_weighted
            [
              (3, oneof_list atoms);
              (2, map3 (fun a o b -> a ^ o ^ b) sub (oneof_list ops) sub);
              ( 4,
                oneof_list Fn.all >>= fun f ->
                let lo, hi = Fn.arity f in
                let hi = match hi with Some h -> min h (lo + 2) | None -> lo + 2 in
                map
                  (fun args -> Fn.name f ^ "(" ^ String.concat "," args ^ ")")
                  (list_size (int_range lo hi) (oneof_weighted [ (9, sub); (1, return "") ])) );
              (1, map (fun a -> "-" ^ a) sub);
              (1, map (fun a -> a ^ "%") sub);
              (1, map (fun a -> "(" ^ a ^ ")") sub);
            ])
      3
  in
  let piece =
    oneof_list
      (atoms @ ops
      @ [ ","; ","; ")"; ")"; "("; "%"; " "; ":" ]
      @ List.map (fun f -> Fn.name f ^ "(") Fn.all)
  in
  oneof_weighted
    [
      (6, map (fun e -> "=" ^ e) expr);
      (2, map (String.concat "") (list_size (int_range 1 14) piece));
      ( 1,
        map2
          (fun a b -> a ^ b)
          (oneof_list corpus)
          (map (String.concat "") (list_size (int_range 0 4) piece)) );
      (1, string_small);
      (* A grown formula with one character cut, doubled or replaced. *)
      ( 2,
        map3
          (fun e i c ->
            let e = "=" ^ e in
            let i = i mod String.length e in
            match c mod 3 with
            | 0 -> String.sub e 0 i ^ String.sub e (i + 1) (String.length e - i - 1)
            | 1 -> String.sub e 0 i ^ String.make 1 e.[i] ^ String.sub e i (String.length e - i)
            | _ ->
                String.sub e 0 i
                ^ String.make 1 "(),:\"'!$%^-#[".[c mod 13]
                ^ String.sub e (i + 1) (String.length e - i - 1))
          expr nat nat );
    ]

let%fixture within_limits (v : Value.t) =
  match v with
  | Text s -> Lfm_base.Utf8.length s <= Value.max_text
  | Array g -> Array.length g.cells <= Value.max_cells
  | Number f -> Float.is_finite f
  | _ -> true

let%test
    "the corpus evaluates without raising, within the limits [budget 100ms: areas of 2^20 cells]" =
  let g = grid () in
  List.for_all
    (fun src ->
      match Parse.parse src with
      | Error _ -> true
      | Ok n -> (
          let c =
            {
              source = source g;
              sheet = "Log";
              row = 3;
              today = 46314;
              volatile = ref false;
              unportable = ignore;
            }
          in
          match formula c n with v -> within_limits v | exception _ -> false))
    corpus

let%prop
    "parse, print, parse gives the same tree; evaluating never raises [budget 100ms: 400 formulas]"
    =
  let g = grid () in
  Fennec_hunt_prop.forall ~count:400 ~print:Fun.id (formula_gen ()) (fun src ->
      match Parse.parse src with
      | Error _ -> true
      | Ok n -> (
          Parse.parse (Print.formula n) = Ok n
          &&
          let c =
            {
              source = source g;
              sheet = "Log";
              row = 3;
              today = 46314;
              volatile = ref false;
              unportable = ignore;
            }
          in
          match formula c n with v -> within_limits v | exception _ -> false))
