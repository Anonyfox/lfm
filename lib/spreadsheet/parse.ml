type resolver = string -> (Ast.t, string) result

type token =
  | Eof
  | Number of string
  | Text of string
  | Ident of string  (** a name: a function, TRUE or FALSE, a cell *)
  | Sheet_ref of string * string  (** a sheet and what follows its [!] *)
  | Place of string
  | Op of string
  | Lparen
  | Rparen
  | Comma
  | Colon
  | Error_lit of Value.error

exception Fail of string

let fail fmt = Printf.ksprintf (fun s -> raise (Fail s)) fmt
let quote = Lfm_base.Text.quote

(* Character classes by code point: ASCII digits make numbers; letters are ASCII's and every other
   letter or digit [Utf8.word] knows. *)
let is_digit c = c >= 0x30 && c <= 0x39

let is_letter c =
  (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || (c >= 0x80 && Lfm_base.Utf8.word c)

let is_space c = Lfm_base.Utf8.is_white c

let semicolon_hint =
  "use , between arguments; lfm stores formulas in the file's English syntax, every app shows its \
   own"

(* By byte, decoding only where a byte is not ASCII: tokens are slices of the source. *)
let lex s =
  let n = String.length s in
  let cp i =
    let c = Char.code (String.unsafe_get s i) in
    if c < 0x80 then c else fst (Lfm_base.Utf8.decode s i)
  in
  let width i = if Char.code s.[i] < 0x80 then 1 else snd (Lfm_base.Utf8.decode s i) in
  let out = ref [] in
  let push t = out := t :: !out in
  let rec skip i ok = if i < n && ok (cp i) then skip (i + width i) ok else i in
  (* The reference after a sheet's !: letters, digits and $. *)
  let ref_end k = skip k (fun c -> is_letter c || is_digit c || c = 0x24) in
  (* Text up to a closing quote, a doubled quote standing for one; the index after it. *)
  let quoted i q =
    let b = Buffer.create 16 in
    let rec go i =
      if i >= n then None
      else if s.[i] = q then
        if i + 1 < n && s.[i + 1] = q then (
          Buffer.add_char b q;
          go (i + 2))
        else Some (Buffer.contents b, i + 1)
      else (
        Buffer.add_char b s.[i];
        go (i + 1))
    in
    go i
  in
  let i = ref 0 in
  while !i < n do
    let c = cp !i in
    if is_space c then i := !i + width !i
    else if c = 0x22 (* double quote *) then
      match quoted (!i + 1) '"' with
      | Some (t, j) ->
          push (Text t);
          i := j
      | None -> fail "unclosed text"
    else if c = 0x5B (* bracket *) then
      match String.index_from_opt s !i ']' with
      | Some j ->
          push (Place (String.sub s (!i + 1) (j - !i - 1)));
          i := j + 1
      | None -> fail "unclosed placeholder"
    else if c = 0x23 (* hash *) then
      let rest = String.uppercase_ascii (String.sub s !i (min 8 (n - !i))) in
      match List.find_opt (fun (code, _) -> String.starts_with ~prefix:code rest) Value.codes with
      | Some (code, e) ->
          push (Error_lit e);
          i := !i + String.length code
      | None -> fail "unknown error value in %s" (quote (String.sub s !i (n - !i)))
    else if is_digit c || (c = 0x2E && !i + 1 < n && is_digit (cp (!i + 1))) then (
      let digit k = k < n && s.[k] >= '0' && s.[k] <= '9' in
      let rec run k = if k < n && (digit k || s.[k] = '.') then run (k + 1) else k in
      let j = run !i in
      let j =
        if
          j < n
          && (s.[j] = 'e' || s.[j] = 'E')
          && (digit (j + 1)
             || ((j + 1 < n && (s.[j + 1] = '-' || s.[j + 1] = '+')) && digit (j + 2)))
        then
          let rec ds k = if digit k then ds (k + 1) else k in
          ds (j + 2)
        else j
      in
      (* 1:1 row ranges are not supported; a digit run is a number. *)
      push (Number (String.sub s !i (j - !i)));
      i := j)
    else if c = 0x27 (* single quote *) then (
      match quoted (!i + 1) '\'' with
      | None -> fail "unclosed sheet name"
      | Some (sheet, j) ->
          if j >= n || s.[j] <> '!' then
            fail "a quoted sheet name must be followed by an exclamation mark";
          let k = ref_end (j + 1) in
          push (Sheet_ref (sheet, String.sub s (j + 1) (k - j - 1)));
          i := k)
    else if is_letter c || c = 0x5F || c = 0x24 then
      let j = skip !i (fun d -> is_letter d || is_digit d || d = 0x5F || d = 0x2E || d = 0x24) in
      if j < n && s.[j] = '!' then (
        let k = ref_end (j + 1) in
        push (Sheet_ref (String.sub s !i (j - !i), String.sub s (j + 1) (k - j - 1)));
        i := k)
      else (
        push (Ident (String.sub s !i (j - !i)));
        i := j)
    else
      match Char.chr (min c 0xFF) with
      | '(' ->
          push Lparen;
          incr i
      | ')' ->
          push Rparen;
          incr i
      | ',' ->
          push Comma;
          incr i
      | ';' -> fail "%s" semicolon_hint
      | ':' ->
          push Colon;
          incr i
      | ('+' | '-' | '*' | '/' | '^' | '&' | '=' | '<' | '>' | '%') when c < 0x80 ->
          let two = if !i + 1 < n then String.sub s !i 2 else "" in
          if two = "<=" || two = ">=" || two = "<>" then (
            push (Op two);
            i := !i + 2)
          else (
            push (Op (String.make 1 s.[!i]));
            incr i)
      | _ -> fail "unexpected character %s" (quote (String.sub s !i (width !i)))
  done;
  Array.of_list (List.rev (Eof :: !out))

(* A1, $A$1, a1: the part of a reference after its sheet. *)
let cell_of s =
  let bad () = fail "%s is not a cell reference or a known name" (quote s) in
  let n = String.length s in
  let i = if n > 0 && s.[0] = '$' then 1 else 0 in
  let j = ref i in
  while !j < n && ((s.[!j] >= 'A' && s.[!j] <= 'Z') || (s.[!j] >= 'a' && s.[!j] <= 'z')) do
    incr j
  done;
  let j = !j in
  if j = i || j - i > 3 then bad ();
  let col = Ast.column_number (String.uppercase_ascii (String.sub s i (j - i))) in
  if col > Ast.max_cols then bad ();
  let abs_row = j < n && s.[j] = '$' in
  let k = if abs_row then j + 1 else j in
  if k >= n then bad ();
  let row = ref 0 in
  for m = k to n - 1 do
    let d = s.[m] in
    if d < '0' || d > '9' then bad ();
    if !row <= Ast.max_rows then row := (!row * 10) + (Char.code d - 48)
  done;
  if !row < 1 || !row > Ast.max_rows then bad ();
  { Ast.col; row = !row; abs_col = i = 1; abs_row }

let reference_of sheet s =
  let sheet = match sheet with Some "" -> None | x -> x in
  { Ast.sheet; cell = cell_of s; here = false; name = None }

let binary_of = function
  | "=" -> Some Ast.Eq
  | "<>" -> Some Ne
  | "<" -> Some Lt
  | ">" -> Some Gt
  | "<=" -> Some Le
  | ">=" -> Some Ge
  | "&" -> Some Concat
  | "+" -> Some Add
  | "-" -> Some Sub
  | "*" -> Some Mul
  | "/" -> Some Div
  | "^" -> Some Pow
  | _ -> None

let show = function
  | Eof -> ""
  | Number s | Ident s | Op s -> s
  | Text s -> "\"" ^ s ^ "\""
  | Sheet_ref (sh, s) -> sh ^ "!" ^ s
  | Place s -> "[" ^ s ^ "]"
  | Lparen -> "("
  | Rparen -> ")"
  | Comma -> ","
  | Colon -> ":"
  | Error_lit e -> Value.code e

let drop_prefix p s =
  if String.starts_with ~prefix:p s then
    String.sub s (String.length p) (String.length s - String.length p)
  else s

let parse_tokens toks resolve =
  let pos = ref 0 in
  let peek () = toks.(!pos) in
  let next () =
    let t = toks.(!pos) in
    if !pos < Array.length toks - 1 then incr pos;
    t
  in
  (* ":B5" after a reference. *)
  let range_tail (n : Ast.t) =
    match (n, peek ()) with
    | Ref from, Colon ->
        if from.here then fail "a placeholder for this row cannot start a range";
        ignore (next ());
        let last =
          match next () with
          | Ident s -> reference_of None s
          | Sheet_ref (sh, s) -> reference_of (Some sh) s
          | _ -> fail "a range needs a cell after the colon"
        in
        (match last.sheet with
        | Some s when Some s <> from.sheet -> fail "a range stays on one sheet"
        | _ -> ());
        Ast.Area { sheet = from.sheet; first = from.cell; last = last.cell }
    | _ -> n
  in
  let rec expr min =
    let left = unary () in
    let rec loop left =
      match peek () with
      | Op o -> (
          match binary_of o with
          | Some op when Ast.precedence op >= min ->
              ignore (next ());
              let p = Ast.precedence op in
              let right = expr (if op = Pow then p else p + 1) in
              loop (Ast.Binary (op, left, right))
          | _ -> left)
      | _ -> left
    in
    loop left
  and unary () =
    match peek () with
    | Op (("-" | "+") as o) ->
        ignore (next ());
        let x = unary () in
        Ast.Unary ((if o = "-" then Neg else Plus), x)
    | _ ->
        let x = ref (primary ()) in
        while peek () = Op "%" do
          ignore (next ());
          x := Ast.Unary (Percent, !x)
        done;
        !x
  and primary () =
    match next () with
    | Number s -> (
        match Value.number_of_text s with
        | Some f -> Ast.Num f
        | None -> fail "bad number %s" (quote s))
    | Text s -> Str s
    | Error_lit e -> Err e
    | Lparen ->
        let x = expr 0 in
        if next () <> Rparen then fail "missing )";
        x
    | Place p -> (
        match resolve with
        | None -> fail "placeholder [%s] outside a workbook" p
        | Some resolve -> ( match resolve p with Ok n -> range_tail n | Error e -> raise (Fail e)))
    | Ident s when peek () = Lparen -> call s
    | Ident s -> (
        match String.uppercase_ascii s with
        | "TRUE" -> Bool true
        | "FALSE" -> Bool false
        | _ -> range_tail (Ref (reference_of None s)))
    | Sheet_ref (sh, s) -> range_tail (Ref (reference_of (Some sh) s))
    | t -> fail "unexpected %s" (quote (show t))
  and call s =
    let name = drop_prefix "_XLWS." (drop_prefix "_XLFN." (String.uppercase_ascii s)) in
    let f =
      match Fn.of_name name with
      | Some f -> f
      | None -> fail "%s is not a function every app computes the same way; use %s" name Fn.hint
    in
    ignore (next ());
    let args = ref [] in
    (if peek () <> Rparen then
       let continue = ref true in
       while !continue do
         (match peek () with
         | Comma | Rparen -> args := None :: !args (* an omitted argument *)
         | _ -> args := Some (expr 0) :: !args);
         if peek () = Comma then ignore (next ()) else continue := false
       done);
    if next () <> Rparen then fail "missing ) after %s(" name;
    let args = Array.of_list (List.rev !args) in
    (match Fn.check_arity f (Array.length args) with
    | Ok () -> ()
    | Error e -> fail "%s: %s" name e);
    Ast.Call (f, args)
  in
  let n = expr 0 in
  if peek () <> Eof then fail "unexpected %s" (quote (show (peek ())));
  n

(* Excel's limit on a formula's length; it also bounds how deep a formula nests. *)
let max_length = 8192

let parse ?resolve src =
  let src = String.trim src in
  let src =
    if String.starts_with ~prefix:"=" src then String.sub src 1 (String.length src - 1) else src
  in
  if Lfm_base.Utf8.length src > max_length then
    Error "a formula holds at most 8,192 characters; split it over helper cells"
  else match parse_tokens (lex src) resolve with n -> Ok n | exception Fail e -> Error e

let reference s = match parse s with Ok (Ref r) when not r.here -> Some r | _ -> None
let all_in s f = String.for_all f s
let lower_letter c = c >= 'a' && c <= 'z'
let digit c = c >= '0' && c <= '9'

(* r[0-9]*c?[0-9]* or c[0-9]*: R1C1 notation. *)
let r1c1 s =
  let n = String.length s in
  let digits i =
    let i = ref i in
    while !i < n && digit s.[!i] do
      incr i
    done;
    !i
  in
  if n = 0 then false
  else if s.[0] = 'c' then digits 1 = n
  else if s.[0] = 'r' then
    let i = digits 1 in
    let i = if i < n && s.[i] = 'c' then i + 1 else i in
    digits i = n
  else false

let definable name =
  let lower = String.lowercase_ascii name in
  let n = String.length lower in
  let shape =
    n >= 1 && n <= 255
    && (lower_letter lower.[0] || lower.[0] = '_')
    && all_in lower (fun c -> lower_letter c || digit c || c = '_' || c = '.')
  in
  let cell_like =
    let i = ref 0 in
    while !i < n && lower_letter lower.[!i] do
      incr i
    done;
    !i >= 1 && !i <= 3 && !i < n
    && all_in (String.sub lower !i (n - !i)) digit
    && Ast.column_number (String.uppercase_ascii (String.sub lower 0 !i)) <= Ast.max_cols
  in
  shape && lower <> "true" && lower <> "false"
  && (not (r1c1 lower))
  && (not cell_like)
  && Fn.of_name (String.uppercase_ascii lower) = None

let%test "definable keeps the names that are not addresses" =
  List.for_all
    (fun (name, want) -> definable name = want)
    [
      ("income", true);
      ("per_day", true);
      ("month_end", true);
      ("goal", true);
      ("x", true);
      ("tax1", false);
      ("ab12", false);
      ("r", false);
      ("c", false);
      ("r1c1", false);
      ("c3", false);
      ("true", false);
      ("sum", false);
      ("xfe1", true);
      ("1abc", false);
      ("größe", false);
    ]

let%fixture err src = match parse src with Error e -> e | Ok _ -> "accepted"

let%test "refused formulas say what to write instead" =
  let hint = Fn.hint in
  err "=XLOOKUP(1,A1:A2,B1:B2)"
  = "XLOOKUP is not a function every app computes the same way; use " ^ hint
  && err "=FILTER(A1:A9,B1:B9>0)" <> "accepted"
  && err "=TEXT(A1,\"dd.mm.yyyy\")" <> "accepted"
  && err "=SUM(A1;A2)" = semicolon_hint
  && err "=SUM(A1" = "missing ) after SUM("
  && err "=XFE1" = "\"XFE1\" is not a cell reference or a known name"
  && err "=A1048577" <> "accepted"
  && err "=[nope]" = "placeholder [nope] outside a workbook"
  && err "=ROUND(1)" = "ROUND: needs at least 2 arguments, has 1"
  && err "=A:A" <> "accepted"
  && err "=1:1" <> "accepted"
  && err "=Log!A1:Other!B2" = "a range stays on one sheet"
  && err "=A0" <> "accepted"
  && err "=A1_2" <> "accepted"
  && err "=#FOO" <> "accepted"
  && err "=\"open" = "unclosed text"
  && err ("=" ^ String.concat "+" (List.init 4096 (fun _ -> "1")) ^ "+1") <> "accepted"
  && err ("=" ^ String.concat "+" (List.init 4096 (fun _ -> "1"))) = "accepted"

let%test "precedence: comparisons, &, + -, * /, ^ to the right; signs bind tighter; % tighter still"
    =
  let p s = Result.get_ok (parse s) in
  p "=-2^2" = Binary (Pow, Unary (Neg, Num 2.), Num 2.)
  && p "=2^3^2" = Binary (Pow, Num 2., Binary (Pow, Num 3., Num 2.))
  && p "=1+2*3" = Binary (Add, Num 1., Binary (Mul, Num 2., Num 3.))
  && p "=1-2-3" = Binary (Sub, Binary (Sub, Num 1., Num 2.), Num 3.)
  && p "=1&2=3" = Binary (Eq, Binary (Concat, Num 1., Num 2.), Num 3.)
  && p "=-5%" = Unary (Neg, Unary (Percent, Num 5.))
  && p "=_xlfn.IFS(TRUE,1)" = Call (IFS, [| Some (Bool true); Some (Num 1.) |])
  && p "=_xlws.sum(1,)" = Call (SUM, [| Some (Num 1.); None |])
  && p "='a''b'!$A$1:B$2"
     = Area
         {
           sheet = Some "a'b";
           first = { col = 1; row = 1; abs_col = true; abs_row = true };
           last = { col = 2; row = 2; abs_col = false; abs_row = true };
         }
  && p "=#n/a" = Err Na
  && p "=1e3+.5" = Binary (Add, Num 1000., Num 0.5)

let%test "placeholders go through the resolver, and may start a range" =
  let resolve = function
    | "income" -> Ok (Ast.Ref (Option.get (reference "$B$4")))
    | ".amount" -> Ok (Ast.Ref { (Option.get (reference "B1")) with here = true })
    | x -> Error ("[" ^ x ^ "] names nothing")
  in
  (match parse ~resolve "=[income]:B9" with Ok (Area _) -> true | _ -> false)
  && parse ~resolve "=[x]" = Error "[x] names nothing"
  && parse ~resolve "=[.amount]:B9" = Error "a placeholder for this row cannot start a range"
