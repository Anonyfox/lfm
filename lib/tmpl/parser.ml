open Ast

(* Words the expression grammar owns, and Jinja's functions the subset refuses: no variable or
   component can take these names. *)
let keywords = [ "and"; "or"; "not"; "in"; "is"; "if"; "else"; "true"; "false"; "none"; "caller" ]
let banned_functions = [ "range"; "dict"; "lipsum"; "namespace"; "cycler"; "joiner" ]
let printable_globals = [ "edition"; "printable"; "data" ]

(* A name a template may bind with set or for: not a word of the grammar, and not one of the names
   every template has (page, site, loop). *)
let bindable ~printable x =
  not
    (List.mem x keywords
    || List.mem x [ "page"; "site"; "loop" ]
    || (printable && List.mem x (printable_globals @ Func.names)))

(* The one shape of every name a template binds, with set or for: snake_case. *)
let snake_case x =
  x <> ""
  && (match x.[0] with 'a' .. 'z' | '_' -> true | _ -> false)
  && String.for_all (function 'a' .. 'z' | '0' .. '9' | '_' -> true | _ -> false) x

let refuse_name loc x =
  raise
    (Problem
       ( loc,
         Printf.sprintf "%s is a name templates already have; it cannot be bound." x,
         "Choose another name." ))

(* The fix for x.m(): the filter that does what the Python method does, where there is one. *)
let method_fix = function
  | ("upper" | "lower" | "replace" | "items" | "join") as m ->
      Printf.sprintf "Use the filter: x | %s." m
  | "strip" -> "Use the filter: x | trim."
  | _ -> "Methods are not in the subset; use one of the fifteen filters."

(* ── Positions inside a tag ── *)

(* The operators and punctuation of an expression: a closed set, so a mistyped one is a compile
   error, not a token that never matches. *)
module Op = struct
  type t =
    | Eq
    | Ne
    | Le
    | Ge
    | Lt
    | Gt
    | Lparen
    | Rparen
    | Lbracket
    | Rbracket
    | Lbrace
    | Rbrace
    | Comma
    | Colon
    | Dot
    | Pipe
    | Tilde
    | Plus
    | Minus
    | Star
    | Percent
    | Assign

  let to_string = function
    | Eq -> "=="
    | Ne -> "!="
    | Le -> "<="
    | Ge -> ">="
    | Lt -> "<"
    | Gt -> ">"
    | Lparen -> "("
    | Rparen -> ")"
    | Lbracket -> "["
    | Rbracket -> "]"
    | Lbrace -> "{"
    | Rbrace -> "}"
    | Comma -> ","
    | Colon -> ":"
    | Dot -> "."
    | Pipe -> "|"
    | Tilde -> "~"
    | Plus -> "+"
    | Minus -> "-"
    | Star -> "*"
    | Percent -> "%"
    | Assign -> "="

  let of_string = function
    | "==" -> Some Eq
    | "!=" -> Some Ne
    | "<=" -> Some Le
    | ">=" -> Some Ge
    | "<" -> Some Lt
    | ">" -> Some Gt
    | "(" -> Some Lparen
    | ")" -> Some Rparen
    | "[" -> Some Lbracket
    | "]" -> Some Rbracket
    | "{" -> Some Lbrace
    | "}" -> Some Rbrace
    | "," -> Some Comma
    | ":" -> Some Colon
    | "." -> Some Dot
    | "|" -> Some Pipe
    | "~" -> Some Tilde
    | "+" -> Some Plus
    | "-" -> Some Minus
    | "*" -> Some Star
    | "%" -> Some Percent
    | "=" -> Some Assign
    | _ -> None
end

(* ── Expression tokens ── *)

type tok = Name of string | Str_t of string | Int_t of int | Float_t of float | Op of Op.t | Eof

let lex_expr (base : loc) s =
  let n = String.length s in
  let toks = ref [] in
  let loc_at = Ast.locator base s in
  let rec go i =
    if i >= n then ()
    else
      match s.[i] with
      | ' ' | '\t' | '\n' | '\r' -> go (i + 1)
      | 'a' .. 'z' | 'A' .. 'Z' | '_' ->
          let j = ref i in
          while
            !j < n
            && match s.[!j] with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false
          do
            incr j
          done;
          toks := (Name (String.sub s i (!j - i)), loc_at i) :: !toks;
          go !j
      | '0' .. '9' ->
          let j = ref i and fl = ref false in
          while
            !j < n
            &&
            match s.[!j] with
            | '0' .. '9' -> true
            | '.' when !j + 1 < n && s.[!j + 1] >= '0' && s.[!j + 1] <= '9' && not !fl ->
                fl := true;
                true
            | _ -> false
          do
            incr j
          done;
          let raw = String.sub s i (!j - i) in
          toks :=
            ( (if !fl then Float_t (float_of_string raw)
               else
                 match int_of_string_opt raw with
                 | Some v -> Int_t v
                 | None ->
                     raise
                       (Problem (loc_at i, "This integer is too large.", "Use a smaller number."))),
              loc_at i )
            :: !toks;
          go !j
      | ('"' | '\'') as q ->
          let b = Buffer.create 16 in
          let rec str j =
            if j >= n then
              raise
                (Problem
                   (loc_at i, "The string is not closed.", Printf.sprintf "Close it with %c." q))
            else if s.[j] = q then j + 1
            else if s.[j] = '\\' && j + 1 < n then
              (* Python's escapes, as Jinja reads them; anything else is a mistake, not a letter. *)
              let hex len =
                if j + 2 + len > n then None
                else
                  let digits = String.sub s (j + 2) len in
                  if
                    String.for_all
                      (function '0' .. '9' | 'a' .. 'f' | 'A' .. 'F' -> true | _ -> false)
                      digits
                  then Some (int_of_string ("0x" ^ digits), j + 2 + len)
                  else None
              in
              let code_point = function
                | Some (v, next) when Uchar.is_valid v ->
                    Buffer.add_utf_8_uchar b (Uchar.of_int v);
                    next
                | _ ->
                    raise
                      (Problem
                         ( loc_at j,
                           "This escape does not name a character.",
                           "Write \\xHH, \\uHHHH or \\UHHHHHHHH with hex digits, or the character \
                            itself." ))
              in
              let one c =
                Buffer.add_char b c;
                j + 2
              in
              str
                (match s.[j + 1] with
                | 'n' -> one '\n'
                | 't' -> one '\t'
                | 'r' -> one '\r'
                | ('\\' | '"' | '\'') as c -> one c
                | 'x' -> code_point (hex 2)
                | 'u' -> code_point (hex 4)
                | 'U' -> code_point (hex 8)
                | c ->
                    raise
                      (Problem
                         ( loc_at j,
                           Printf.sprintf "\\%c is not an escape templates know." c,
                           "Use \\n, \\t, \\r, \\\\, \\\", \\', \\xHH, \\uHHHH or \\UHHHHHHHH; \
                            write a backslash as \\\\." )))
            else (
              Buffer.add_char b s.[j];
              str (j + 1))
          in
          let j = str (i + 1) in
          toks := (Str_t (Buffer.contents b), loc_at i) :: !toks;
          go j
      | c when Char.code c >= 0x80 ->
          (* Name the character, not its first byte: typographic quotes from a chat window are the
             usual case. *)
          let d = String.get_utf_8_uchar s i in
          let u = Uchar.to_int (Uchar.utf_decode_uchar d) in
          let shown = String.sub s i (Uchar.utf_decode_length d) in
          raise
            (Problem
               ( loc_at i,
                 Printf.sprintf "%s (U+%04X) is not part of a template expression." shown u,
                 match u with
                 | u when Lfm_base.Utf8.quote_mark u || Lfm_base.Utf8.single_quote u ->
                     "Use straight quotes, \" or ', around strings."
                 | _ -> "Names are ASCII letters, digits and _; put other text in a string." ))
      | _ ->
          let two = if i + 1 < n then String.sub s i 2 else "" in
          let op, len =
            match two with
            | "==" | "!=" | "<=" | ">=" | "//" | "**" -> (two, 2)
            | _ -> (String.make 1 s.[i], 1)
          in
          (match Op.of_string op with
          | Some o -> toks := (Op o, loc_at i) :: !toks
          | None -> (
              match op with
              | "/" | "//" ->
                  raise
                    (Problem
                       ( loc_at i,
                         "Division is not in the subset.",
                         "Pages do not divide; put the computed value in config." ))
              | "**" ->
                  raise
                    (Problem
                       ( loc_at i,
                         "Powers are not in the subset.",
                         "Put the computed value in config." ))
              | _ ->
                  raise
                    (Problem
                       ( loc_at i,
                         Printf.sprintf "%s is not part of a template expression."
                           (Lfm_base.Text.quote op),
                         "Remove it." ))));
          go (i + len)
  in
  go 0;
  Array.of_list (List.rev ((Eof, loc_at n) :: !toks))

(* ── Pratt parser over one tag's tokens ── *)

(* [printable]: the printable dialect (6.6), with its functions and the batch filter. *)
type p = { toks : (tok * loc) array; mutable k : int; mutable depth : int; printable : bool }

(* Nesting deeper than any template needs, far shallower than the stack. *)
let max_depth = 128
let peek p = fst p.toks.(p.k)
let ploc p = snd p.toks.(p.k)

(* The token after the next; the end past the last. *)
let peek2 p = if p.k + 1 < Array.length p.toks then fst p.toks.(p.k + 1) else Eof
let bump p = if p.k < Array.length p.toks - 1 then p.k <- p.k + 1
let fail p what fix = raise (Problem (ploc p, what, fix))

let eat p o =
  if peek p = Op o then (
    bump p;
    true)
  else false

let expect p o =
  if not (eat p o) then
    fail p
      (Printf.sprintf "Expected %s here." (Op.to_string o))
      (Printf.sprintf "Add %s." (Op.to_string o))

let is_kw p w = peek p = Name w

let name p =
  match peek p with
  | Name x ->
      bump p;
      x
  | _ -> fail p "Expected a name here." "Write a name such as page.title."

let mk loc e = { e; loc }

let too_deep p =
  raise
    (Problem
       ( snd p.toks.(p.k),
         Printf.sprintf "The expression is nested more than %d deep." max_depth,
         "Split it: compute parts with {% set %}." ))

(* One level deeper: every recursion of the grammar counts, so no input outgrows the stack. *)
let nest p f =
  if p.depth >= max_depth then too_deep p;
  p.depth <- p.depth + 1;
  let e = f () in
  p.depth <- p.depth - 1;
  e

(* A chain (a ~ b ~ c, a.b.c, x | f | g) is parsed by a loop, but each link makes the tree one level
   deeper, and every later walk of it recurses: each link counts against the same limit. [chain p
   f] runs the loop [f] and gives back the depth it took. *)
let link p =
  if p.depth >= max_depth then too_deep p;
  p.depth <- p.depth + 1

let chain p f =
  let d = p.depth in
  let e = f () in
  p.depth <- d;
  e

(* The fix for a filter call that does not fit its filter. *)
let usage_fix name = "Write " ^ Ast.filter_usage name ^ "."

(* A filter call resolved with its arguments, or the first way it does not fit the filter: too many
   or too few positional arguments, a keyword it does not know, one it cannot do without. *)
let resolve l name args kwargs =
  let refuse what = raise (Problem (l, what, usage_fix name)) in
  let positional lo hi =
    let n = List.length args in
    if n < lo || n > hi then
      refuse
        (match (lo, hi) with
        | 0, 0 -> Printf.sprintf "%s takes no positional arguments." name
        | l, h when l = h -> Printf.sprintf "%s takes %d positional arguments, not %d." name l n
        | l, h -> Printf.sprintf "%s takes %d to %d positional arguments, not %d." name l h n)
  in
  let keywords known =
    List.iter
      (fun (k, _) ->
        if not (List.mem k known) then refuse (Printf.sprintf "%s has no argument %s." name k))
      kwargs
  in
  let plain f =
    positional 0 0;
    keywords [];
    f
  in
  match name with
  | "lower" -> plain Lower
  | "upper" -> plain Upper
  | "trim" -> plain Trim
  | "length" -> plain Length
  | "first" -> plain First
  | "last" -> plain Last
  | "reverse" -> plain Reverse
  | "items" -> plain Items
  | "tojson" -> plain Tojson
  | "replace" -> (
      positional 2 2;
      keywords [];
      match args with [ a; b ] -> Replace (a, b) | _ -> assert false)
  | "join" ->
      positional 0 1;
      keywords [];
      Join (List.nth_opt args 0)
  | "sort" ->
      positional 0 0;
      keywords [ "attribute"; "reverse"; "case_sensitive" ];
      let kw k = List.assoc_opt k kwargs in
      Sort
        { attribute = kw "attribute"; reverse = kw "reverse"; case_sensitive = kw "case_sensitive" }
  | "selectattr" | "rejectattr" -> (
      positional 1 3;
      keywords [];
      let select field test = Select { reject = name = "rejectattr"; field; test } in
      match args with
      | [ field ] -> select field Truthy
      | [ field; { e = Str "defined"; _ } ] -> select field Defined
      | [ field; { e = Str "none"; _ } ] -> select field Null
      | [ field; { e = Str "eq"; _ }; v ] -> select field (Equals v)
      | _ ->
          refuse (Printf.sprintf "%s tests with \"eq\" and a value, \"defined\" or \"none\"." name))
  | "batch" -> (
      positional 1 1;
      keywords [];
      match args with [ n ] -> Batch n | _ -> assert false)
  | "map" -> (
      positional 0 0;
      keywords [ "attribute" ];
      match List.assoc_opt "attribute" kwargs with
      | Some a -> Map_attr a
      | None -> refuse "map needs attribute=….")
  | _ -> refuse (Printf.sprintf "%s is not one of the fifteen filters." name)

let rec expr p = nest p (fun () -> inline_if p)

and inline_if p =
  let a = or_ p in
  if is_kw p "if" then (
    bump p;
    let cond = or_ p in
    if not (is_kw p "else") then fail p "An inline if needs its else." "Write: a if cond else b.";
    bump p;
    let else_ = nest p (fun () -> inline_if p) in
    mk a.loc (Cond { cond; then_ = a; else_ }))
  else a

and or_ p =
  chain p @@ fun () ->
  let a = ref (and_ p) in
  while is_kw p "or" do
    link p;
    bump p;
    let b = and_ p in
    a := mk !a.loc (Binop (Or, !a, b))
  done;
  !a

and and_ p =
  chain p @@ fun () ->
  let a = ref (not_ p) in
  while is_kw p "and" do
    link p;
    bump p;
    let b = not_ p in
    a := mk !a.loc (Binop (And, !a, b))
  done;
  !a

and not_ p =
  if is_kw p "not" then (
    let l = ploc p in
    bump p;
    mk l (Not (nest p (fun () -> not_ p))))
  else compare_ p

and compare_ p =
  chain p @@ fun () ->
  let a = ref (add p) in
  let rec loop () =
    let op =
      match peek p with
      | Op Op.Eq -> Some Eq
      | Op Op.Ne -> Some Ne
      | Op Op.Lt -> Some Lt
      | Op Op.Le -> Some Le
      | Op Op.Gt -> Some Gt
      | Op Op.Ge -> Some Ge
      | Name "in" -> Some In
      | Name "not" when match peek2 p with Name "in" -> true | _ -> false -> Some Not_in
      | _ -> None
    in
    match (op, !a) with
    (* Jinja chains comparisons (a < b < c is a < b and b < c); one would read it as (a < b) < c.
       Neither is guessed: a second comparison is refused. *)
    | Some _, { e = Binop ((Eq | Ne | Lt | Le | Gt | Ge | In | Not_in), _, _); _ } ->
        fail p "Comparisons do not chain here." "Write each one apart: a < b and b < c."
    | Some o, _ ->
        link p;
        bump p;
        if o = Not_in then bump p;
        let b = add p in
        a := mk !a.loc (Binop (o, !a, b));
        loop ()
    | None, _ -> ()
  in
  loop ();
  !a

and add p =
  chain p @@ fun () ->
  let a = ref (concat p) in
  let rec loop () =
    match peek p with
    | Op Op.Plus ->
        link p;
        bump p;
        let b = concat p in
        a := mk !a.loc (Binop (Add, !a, b));
        loop ()
    | Op Op.Minus ->
        link p;
        bump p;
        let b = concat p in
        a := mk !a.loc (Binop (Sub, !a, b));
        loop ()
    | _ -> ()
  in
  loop ();
  !a

and concat p =
  chain p @@ fun () ->
  let a = ref (mul p) in
  while peek p = Op Op.Tilde do
    link p;
    bump p;
    let b = mul p in
    a := mk !a.loc (Binop (Concat, !a, b))
  done;
  !a

and mul p =
  chain p @@ fun () ->
  let a = ref (unary p) in
  let rec loop () =
    match peek p with
    | Op Op.Star ->
        link p;
        bump p;
        let b = unary p in
        a := mk !a.loc (Binop (Mul, !a, b));
        loop ()
    | Op Op.Percent ->
        link p;
        bump p;
        let b = unary p in
        a := mk !a.loc (Binop (Mod, !a, b));
        loop ()
    | _ -> ()
  in
  loop ();
  !a

(* As Jinja: the minus binds to its operand first, then filters apply: -x | length is (-x) | length. *)
and unary p = chain p @@ fun () -> filters_and_tests p (negation p)

and negation p =
  if peek p = Op Op.Minus then (
    let l = ploc p in
    bump p;
    mk l (Neg (nest p (fun () -> negation p))))
  else chain p @@ fun () -> postfix p (primary p)

and primary p =
  let l = ploc p in
  match peek p with
  | Str_t s ->
      bump p;
      mk l (Str s)
  | Int_t i ->
      bump p;
      mk l (Int i)
  | Float_t f ->
      bump p;
      mk l (Float f)
  | Name (("true" | "false") as b) ->
      bump p;
      mk l (Bool (b = "true"))
  | Name "none" ->
      bump p;
      mk l None_
  | Name (("True" | "False" | "None") as w) ->
      fail p (w ^ " is Python's spelling.")
        (Printf.sprintf "Write %s; lfm fmt lowercases it." (String.lowercase_ascii w))
  | Name "caller" ->
      bump p;
      expect p Op.Lparen;
      expect p Op.Rparen;
      mk l Caller
  | Name x when peek2 p = Op Op.Lparen && p.printable && List.mem x Func.names ->
      bump p;
      bump p;
      let args, kwargs = arguments p in
      mk l (Fn { name = x; args; kwargs })
  | Name x when peek2 p = Op Op.Lparen ->
      bump p;
      bump p;
      if List.mem x banned_functions then
        raise
          (Problem
             ( l,
               x ^ "() is not in the subset.",
               "Templates have no functions; loop over a config list instead." ));
      let kwargs = kwargs p in
      mk l (Call { name = x; kwargs })
  | Name x ->
      bump p;
      mk l (Var x)
  | Op Op.Lparen ->
      bump p;
      let e = expr p in
      expect p Op.Rparen;
      e
  | Op Op.Lbracket ->
      bump p;
      let items = ref [] in
      if not (eat p Op.Rbracket) then (
        items := [ expr p ];
        while eat p Op.Comma do
          if peek p <> Op Op.Rbracket then items := expr p :: !items
        done;
        expect p Op.Rbracket);
      mk l (List (List.rev !items))
  | Op Op.Lbrace ->
      bump p;
      let items = ref [] in
      let entry () =
        let k =
          match peek p with
          | Str_t s ->
              bump p;
              s
          | _ -> fail p "Map keys are strings." "Quote the key: {\"src\": x}."
        in
        if List.mem_assoc k !items then
          fail p
            (Printf.sprintf "The key %s is given twice." (Lfm_base.Text.quote k))
            "Give each key once.";
        expect p Op.Colon;
        items := (k, expr p) :: !items
      in
      if not (eat p Op.Rbrace) then (
        entry ();
        while eat p Op.Comma do
          if peek p <> Op Op.Rbrace then entry ()
        done;
        expect p Op.Rbrace);
      mk l (Map (List.rev !items))
  | Eof -> fail p "Expected an expression." "Complete the expression."
  | Op o -> fail p (Printf.sprintf "Unexpected %s." (Op.to_string o)) "Check the expression."

(* A function's arguments, as in Jinja: positional ones, then named ones. *)
and arguments p =
  let args = ref [] and kw = ref [] in
  if not (eat p Op.Rparen) then (
    let one () =
      match (peek p, peek2 p) with
      | Name k, Op Op.Assign ->
          if List.mem_assoc k !kw then
            fail p (Printf.sprintf "%s is given twice." k) "Give each argument once.";
          bump p;
          bump p;
          kw := (k, expr p) :: !kw
      | _ ->
          if !kw <> [] then
            fail p "A positional argument follows a named one."
              "Put positional arguments first: sudoku(\"hard\", seed=3).";
          args := expr p :: !args
    in
    one ();
    while eat p Op.Comma do
      if peek p <> Op Op.Rparen then one ()
    done;
    expect p Op.Rparen);
  (List.rev !args, List.rev !kw)

and kwargs p =
  let acc = ref [] in
  if not (eat p Op.Rparen) then (
    let one () =
      match (peek p, peek2 p) with
      | Name k, Op Op.Assign ->
          if List.mem_assoc k !acc then
            fail p (Printf.sprintf "%s is given twice." k) "Give each argument once.";
          bump p;
          bump p;
          acc := (k, expr p) :: !acc
      | _ -> fail p "Arguments must be named." "Write name=value: card(title=page.title)."
    in
    one ();
    while eat p Op.Comma do
      if peek p <> Op Op.Rparen then one ()
    done;
    expect p Op.Rparen);
  List.rev !acc

and postfix p a =
  match peek p with
  | Op Op.Dot ->
      link p;
      bump p;
      let l = ploc p in
      let field =
        match peek p with
        | Name x ->
            bump p;
            x
        | Int_t i ->
            bump p;
            string_of_int i
        | _ -> fail p "Expected a name after the dot." "Write a.b."
      in
      if peek p = Op Op.Lparen then
        raise
          (Problem
             ( l,
               Printf.sprintf ".%s() is a method call, which the subset has no." field,
               method_fix field ));
      postfix p (mk a.loc (Attr (a, field)))
  | Op Op.Lbracket ->
      link p;
      bump p;
      if eat p Op.Colon then (
        let hi = if peek p = Op Op.Rbracket then None else Some (expr p) in
        expect p Op.Rbracket;
        postfix p (mk a.loc (Slice (a, None, hi))))
      else
        let i = expr p in
        if eat p Op.Colon then (
          let hi = if peek p = Op Op.Rbracket then None else Some (expr p) in
          expect p Op.Rbracket;
          postfix p (mk a.loc (Slice (a, Some i, hi))))
        else (
          expect p Op.Rbracket;
          postfix p (mk a.loc (Index (a, i))))
  | Op Op.Lparen ->
      fail p "Only components are called."
        "Call a component by name with named arguments: card(title=…)."
  | _ -> a

and filters_and_tests p a =
  match peek p with
  | Op Op.Pipe ->
      link p;
      bump p;
      let l = ploc p in
      let f = name p in
      let () =
        if not (List.mem f Ast.filter_names || (p.printable && List.mem f Ast.printable_filters))
        then
          raise
            (Problem
               ( l,
                 Printf.sprintf "%s is not one of the fifteen filters." f,
                 match f with
                 | "default" | "d" ->
                     "There are no defaults: every value is set in config, or guarded with is \
                      defined."
                 | "safe" -> "Config text is always escaped; put markup in the HTML, not in config."
                 | "escape" | "e" -> "Escaping is automatic; remove the filter."
                 | "title" | "capitalize" -> "Write the text as it should appear in config."
                 | "batch" ->
                     "batch is for printables (printable.html); pages loop over config lists."
                 | _ -> "Use one of: " ^ String.concat ", " Ast.filter_names ^ "." ))
      in
      let args, kwargs =
        if eat p Op.Lparen then (
          let args = ref [] and kw = ref [] in
          let one () =
            match (peek p, peek2 p) with
            | Name k, Op Op.Assign ->
                if List.mem_assoc k !kw then
                  fail p (Printf.sprintf "%s is given twice." k) (usage_fix f);
                bump p;
                bump p;
                kw := (k, expr p) :: !kw
            | _ -> args := expr p :: !args
          in
          if not (eat p Op.Rparen) then (
            one ();
            (* A trailing comma is fine, as in lists, maps and component arguments. *)
            while eat p Op.Comma do
              if peek p <> Op Op.Rparen then one ()
            done;
            expect p Op.Rparen);
          (List.rev !args, List.rev !kw))
        else ([], [])
      in
      filters_and_tests p (mk a.loc (Filter { arg = a; filter = resolve l f args kwargs }))
  | Name "is" ->
      link p;
      bump p;
      let negated =
        if is_kw p "not" then (
          bump p;
          true)
        else false
      in
      let l = ploc p in
      let t = name p in
      let test =
        match t with
        | "defined" -> Is_defined
        | "none" -> Is_none
        | "eq" -> Is_eq (unary p)
        | _ ->
            raise
              (Problem
                 ( l,
                   Printf.sprintf "%s is not a test in the subset." t,
                   "Use is defined, is none or is eq." ))
      in
      mk a.loc (Test { arg = a; test; negated })
  | _ -> a

(* and/or/not only where a condition is expected (5.4): elsewhere they would be hidden defaults. An
   inline if's condition is one; everything else inside an expression is a value. *)
let rec check_values ~cond (e : expr) =
  match e.e with
  | Binop ((And | Or), a, b) ->
      if not cond then
        raise
          (Problem
             ( e.loc,
               "and/or outside a condition return an operand: a hidden default.",
               "Write x if cond else y." ));
      check_values ~cond a;
      check_values ~cond b
  | Not a ->
      if not cond then
        raise
          (Problem
             ( e.loc,
               "not is only for conditions.",
               "Use it inside {% if %} or an inline if's condition." ));
      check_values ~cond a
  | Cond { cond = k; then_; else_ } ->
      check_values ~cond:true k;
      check_values ~cond:false then_;
      check_values ~cond:false else_
  | _ -> List.iter (check_values ~cond:false) (Ast.children e)

let parse_expr_unchecked ~printable loc body =
  let p = { toks = lex_expr loc body; k = 0; depth = 0; printable } in
  let e = expr p in
  if peek p <> Eof then
    fail p "Unexpected text after the expression." "Remove it, or close the tag.";
  e

let parse_expr ~printable ~cond loc body =
  let e = parse_expr_unchecked ~printable loc body in
  check_values ~cond e;
  e

(* One expression on its own, as a tag would hold it, without the checks of where it is used: for
   the formatter, which proves its output by parsing whole templates. *)
let expression body =
  match parse_expr_unchecked ~printable:true { line = 1; column = 1 } body with
  | e -> Ok e
  | exception Problem (_, w, _) -> Error w

(* ── Statements ── *)

(* A statement's keyword and the rest, split at the first whitespace of any kind, with the location
   where the rest starts: every expression is located exactly. *)
let split_first (loc : loc) body =
  let n = String.length body in
  let rec skip i = if i < n && Lfm_base.Text.is_space body.[i] then skip (i + 1) else i in
  let rec word i = if i < n && not (Lfm_base.Text.is_space body.[i]) then word (i + 1) else i in
  let i = skip 0 in
  let j = word i in
  let k = skip j in
  let rec back e = if e > k && Lfm_base.Text.is_space body.[e - 1] then back (e - 1) else e in
  (String.sub body i (j - i), String.sub body k (back n - k), Ast.locator loc body k)

let banned =
  [
    ("macro", "Make it a component: a folder in _shared/ (section 5.3).");
    ("include", "Make it a component and call it.");
    ("import", "Components are in scope everywhere; remove the import.");
    ("from", "Components are in scope everywhere; remove the import.");
    ("extends", "Use components for shared parts; a page is one template.");
    ("block", "Use components for shared parts; a page is one template.");
    ("with", "Use {% set %}.");
    ("filter", "Apply the filter to the value: {{ x | upper }}.");
    ("do", "Templates have no side effects; remove it.");
    ("break", "Filter the list first with selectattr.");
    ("continue", "Filter the list first with selectattr.");
  ]

let dialect_printable file = Filename.basename file = "printable.html"

let parse ~file src =
  let printable = dialect_printable file in
  let src = Lfm_base.Text.strip_bom src in
  let to_diag (l : loc) what fix =
    Lfm_base.Rule.at Tmpl_rules.syntax file ~line:l.line ~column:l.column what ~fix
  in
  match Lexer.tokens src with
  | exception Problem (l, w, f) -> Error (to_diag l w f)
  | toks -> (
      let toks = ref toks in
      let next () =
        match !toks with
        | t :: r ->
            toks := r;
            Some t
        | [] -> None
      in
      (* Parse nodes until one of [stops] (a statement keyword) or the end. Returns nodes and the stop. *)
      let depth = ref 0 and opened = ref { line = 1; column = 1 } in
      let rec nodes stops =
        (* Blocks nest as deep as any page needs, not as deep as the stack allows. *)
        if !depth > max_depth then
          raise
            (Problem
               ( !opened,
                 Printf.sprintf "Blocks are nested more than %d deep." max_depth,
                 "Use a component for the repeated part." ));
        incr depth;
        let r = nodes_in stops in
        decr depth;
        r
      and nodes_in stops =
        let acc = ref [] in
        let rec loop () =
          match next () with
          | None -> (List.rev !acc, None)
          | Some (Lexer.Text (s, l)) ->
              acc := Text (s, l) :: !acc;
              loop ()
          | Some (Lexer.Tag { kind = Print; body; body_loc; _ }) ->
              acc := Print (parse_expr ~printable ~cond:false body_loc body) :: !acc;
              loop ()
          | Some (Lexer.Tag { kind = Stmt; body; loc; body_loc }) -> (
              let kw, rest, rest_loc = split_first body_loc body in
              if List.mem kw stops then (
                (* else and the end tags take nothing: {% else if x %} is not an elif. *)
                if kw <> "elif" && rest <> "" then
                  raise
                    (Problem
                       ( rest_loc,
                         Printf.sprintf "{%% %s %%} takes nothing after %s." kw kw,
                         if kw = "else" then
                           "Write {% elif condition %} for another branch, or {% else %} alone."
                         else Printf.sprintf "Write {%% %s %%} alone." kw ));
                (List.rev !acc, Some (kw, rest, loc, rest_loc)))
              else
                match (kw, List.assoc_opt kw banned) with
                | _, Some fix ->
                    raise (Problem (loc, Printf.sprintf "{%% %s %%} is not in the subset." kw, fix))
                | kw, None -> (
                    match kw with
                    | "if" ->
                        acc := if_ loc rest_loc rest :: !acc;
                        loop ()
                    | "for" ->
                        acc := for_ loc rest_loc rest :: !acc;
                        loop ()
                    | "set" ->
                        acc := set_ loc rest_loc rest :: !acc;
                        loop ()
                    | "call" ->
                        acc := call_ loc rest_loc rest :: !acc;
                        loop ()
                    | "elif" | "else" | "endif" | "endfor" | "endcall" ->
                        raise
                          (Problem
                             ( loc,
                               Printf.sprintf "{%% %s %%} without its opening tag." kw,
                               "Remove it, or open the block it closes." ))
                    | _ ->
                        raise
                          (Problem
                             ( loc,
                               Printf.sprintf "Unknown statement %s." (Lfm_base.Text.quote kw),
                               "Use if, for, set or call." ))))
        in
        loop ()
      and if_ loc cond_loc cond =
        opened := loc;
        let branches = ref [] and else_ = ref None in
        let rec go cond_loc cond =
          let c = parse_expr ~printable ~cond:true cond_loc cond in
          let body, stop = nodes [ "elif"; "else"; "endif" ] in
          branches := (c, body) :: !branches;
          match stop with
          | Some ("elif", rest, _, rest_loc) -> go rest_loc rest
          | Some ("else", _, _, _) -> (
              let body, stop = nodes [ "endif" ] in
              else_ := Some body;
              match stop with
              | Some _ -> ()
              | None -> raise (Problem (loc, "{% if %} is never closed.", "Add {% endif %}.")))
          | Some _ -> ()
          | None -> raise (Problem (loc, "{% if %} is never closed.", "Add {% endif %}."))
        in
        go cond_loc cond;
        If { branches = List.rev !branches; else_ = !else_; loc }
      and for_ loc rest_loc rest =
        opened := loc;
        (* The names and the iterable come from one token stream: the iterable is never rebuilt from
           words, so its strings and its positions stay exactly as written. *)
        let p = { toks = lex_expr rest_loc rest; k = 0; depth = 0; printable } in
        let needs () =
          raise
            (Problem (loc, "A for loop needs: for x in list.", "Write {% for x in page.items %}."))
        in
        let rec names acc =
          match peek p with
          | Name x when x <> "in" ->
              if not (bindable ~printable x) then refuse_name (ploc p) x;
              if not (snake_case x) then
                raise
                  (Problem
                     ( ploc p,
                       Printf.sprintf "%s is not a name to bind." (Lfm_base.Text.quote x),
                       "Use a snake_case name: {% for item in … %}." ));
              if List.mem x acc then
                raise (Problem (ploc p, Printf.sprintf "%s is bound twice." x, "Use two names."));
              bump p;
              if eat p Op.Comma then names (x :: acc)
              else if is_kw p "in" then List.rev (x :: acc)
              else needs ()
          | _ -> needs ()
        in
        let names = names [] in
        if not (is_kw p "in") then needs ();
        bump p;
        let targets =
          match names with
          | [ x ] -> One x
          | [ k; v ] -> Pair (k, v)
          | _ ->
              raise
                (Problem
                   ( loc,
                     "A for loop binds one name, or two for k, v.",
                     "Write for x in … or for k, v in … | items." ))
        in
        (* The iterable has no inline if, so a trailing `if` is recognised as `for … if`. *)
        let it = or_ p in
        if is_kw p "if" then
          raise
            (Problem
               ( ploc p,
                 "for … if is not in the subset.",
                 "Filter the list with selectattr, which keeps loop.last and the counts right." ));
        if peek p <> Eof then fail p "Unexpected text after the list." "Remove it.";
        check_values ~cond:false it;
        let body, stop = nodes [ "else"; "endfor" ] in
        match stop with
        | Some ("else", _, _, _) -> (
            let empty, stop = nodes [ "endfor" ] in
            match stop with
            | Some _ -> For { targets; iter = it; body; empty = Some empty; loc }
            | None -> raise (Problem (loc, "{% for %} is never closed.", "Add {% endfor %}.")))
        | Some _ -> For { targets; iter = it; body; empty = None; loc }
        | None -> raise (Problem (loc, "{% for %} is never closed.", "Add {% endfor %}."))
      and set_ loc rest_loc rest =
        match String.index_opt rest '=' with
        | None ->
            raise (Problem (loc, "Block set is not in the subset.", "Write {% set x = value %}."))
        | Some i ->
            let name = String.trim (String.sub rest 0 i) in
            if name <> "" && not (bindable ~printable name) then refuse_name loc name;
            if not (snake_case name) then
              raise
                (Problem
                   ( loc,
                     Printf.sprintf "%s is not a name to set." (Lfm_base.Text.quote name),
                     "Use a snake_case name: {% set total_price = … %}." ));
            Set
              {
                name;
                value =
                  parse_expr ~printable ~cond:false
                    (Ast.locator rest_loc rest (i + 1))
                    (String.sub rest (i + 1) (String.length rest - i - 1));
                loc;
              }
      and call_ loc rest_loc rest =
        opened := loc;
        let e = parse_expr ~printable ~cond:false rest_loc rest in
        match e.e with
        | Call { name; kwargs } -> (
            let body, stop = nodes [ "endcall" ] in
            match stop with
            | Some _ -> Call_block { name; kwargs; body; loc }
            | None -> raise (Problem (loc, "{% call %} is never closed.", "Add {% endcall %}.")))
        | _ ->
            raise
              (Problem
                 ( loc,
                   "{% call %} needs a component call.",
                   "Write {% call card(title=…) %}…{% endcall %}." ))
      in
      (* At the top there are no stops: a stray end tag is refused inside. *)
      match fst (nodes []) with
      | ns -> Ok { file; nodes = ns }
      | exception Problem (l, w, f) -> Error (to_diag l w f))

(* ── Tests ── *)

let%fixture ok s = match parse ~file:"t.html" s with Ok t -> Some t.nodes | Error _ -> None
let%fixture err s = match parse ~file:"t.html" s with Error d -> Some d | Ok _ -> None

let%test "precedence: filters bind tight, ~ below +, comparisons below" =
  match ok "{{ a ~ b | upper }}{% if x + 1 == 2 and not y %}z{% endif %}" with
  | Some
      [
        Print { e = Binop (Concat, { e = Var "a"; _ }, { e = Filter { filter = Upper; _ }; _ }); _ };
        If
          {
            branches =
              [
                ( {
                    e =
                      Binop
                        ( And,
                          { e = Binop (Eq, { e = Binop (Add, _, _); _ }, _); _ },
                          { e = Not _; _ } );
                    _;
                  },
                  [ Text ("z", _) ] );
              ];
            _;
          };
      ] ->
      true
  | _ -> false

let%test "components with named arguments, call blocks and caller" =
  match
    ok
      {|{{ card(title=page.title, n=1) }}{% call card(title="x") %}<p>{{ caller() }}</p>{% endcall %}|}
  with
  | Some
      [
        Print { e = Call { name = "card"; kwargs = [ ("title", _); ("n", _) ] }; _ };
        Call_block
          {
            name = "card";
            body = [ Text ("<p>", _); Print { e = Caller; _ }; Text ("</p>", _) ];
            _;
          };
      ] ->
      true
  | _ -> false

let%test "for with else, two targets, slices and maps" =
  match
    ok "{% for k, v in m | items %}{{ k }}{% else %}-{% endfor %}{{ xs[:3] }}{{ {\"a\": 1} }}"
  with
  | Some
      [
        For { targets = Pair ("k", "v"); empty = Some [ Text ("-", _) ]; _ };
        Print { e = Slice (_, None, Some _); _ };
        Print { e = Map [ ("a", _) ]; _ };
      ] ->
      true
  | _ -> false

let%test "everything outside the subset is an error with a fix" =
  List.for_all
    (fun (src, fix) -> match err src with Some d -> d.fix = fix | None -> false)
    [
      ( "{{ x | default('a') }}",
        "There are no defaults: every value is set in config, or guarded with is defined." );
      ("{{ a or b }}", "Write x if cond else y.");
      ("{{ a / 2 }}", "Pages do not divide; put the computed value in config.");
      ("{{ page.title.upper() }}", "Use the filter: x | upper.");
      ("{{ card('x') }}", "Write name=value: card(title=page.title).");
      ("{% include 'x' %}", "Make it a component and call it.");
      ( "{% for x in xs if x %}{% endfor %}",
        "Filter the list with selectattr, which keeps loop.last and the counts right." );
      ("{{ None }}", "Write none; lfm fmt lowercases it.");
      ("{% if x %}", "Add {% endif %}.");
      ("{{ a if b }}", "Write: a if cond else b.");
    ]

let%test "errors carry the location of the offending token" =
  match err "line one\n  {{ page.title | shout }}" with
  | Some { location = Some { at = Some { line = 2; column = 19 }; _ }; _ } -> true
  | _ -> false

let%prop "never raises on any input [budget 200ms: 100 random inputs]" =
 fun (s : string) ->
  ignore (parse ~file:"f" s);
  true

let%prop "never raises on template-like input [budget 300ms: 500 generated templates]" =
  Fennec_hunt_prop.forall ~count:500 Lfm_testkit.template_gen (fun s ->
      ignore (parse ~file:"f" s);
      true)

let%test "statements split at any whitespace; for keeps its iterable as written" =
  (match
     ok "{% if\tx %}a{% elif\n y %}b{% endif %}{% for\nx in\n['a  b'] %}{{ x }}{% endfor %}"
   with
    | Some
        [
          If { branches = [ _; _ ]; _ };
          For { targets = One "x"; iter = { e = List [ { e = Str "a  b"; _ } ]; _ }; _ };
        ] ->
        true
    | _ -> false)
  && (match ok "{% for k , v in m | items %}{% endfor %}" with
    | Some [ For { targets = Pair ("k", "v"); _ } ] -> true
    | _ -> false)
  && err "{% for in xs %}{% endfor %}" <> None

let%test "an error in an elif is located in the elif, not the if" =
  match err "{% if a %}\n\n{% elif b | bogus %}{% endif %}" with
  | Some { location = Some { at = Some { line = 3; column = c }; _ }; _ } -> c > 10
  | _ -> false

let%test "else and the end tags take nothing after them; set names start with a letter" =
  let refused s = err s <> None in
  refused "{% if a %}x{% else if b %}y{% endif %}"
  && refused "{% for x in xs %}{{ x }}{% endfor junk %}"
  && refused "{% if a %}x{% endif a %}"
  && refused "{% set 1x = 2 %}"
  && ok "{% if a %}x{% elif b %}y{% else %}z{% endif %}{% set _x = 1 %}" <> None

let%test "string escapes: Python's set, anything else refused" =
  let str src = match ok src with Some [ Ast.Print { e = Ast.Str v; _ } ] -> Some v | _ -> None in
  str {|{{ "a\rb" }}|} = Some "a\rb"
  && str {|{{ "caf\u00e9" }}|} = Some "caf\xc3\xa9"
  && str {|{{ "\x41\U0001F600" }}|} = Some "A\xf0\x9f\x98\x80"
  && str {|{{ 'it\'s' }}|} = Some "it's"
  && err {|{{ "\q" }}|} <> None
  && err {|{{ "\ud800" }}|} <> None
  && err {|{{ "\x_1" }}|} <> None

let%test "a non-ASCII character is named, and typographic quotes get their fix" =
  (match err "{{ \xe2\x80\x9cx\xe2\x80\x9d }}" with
    | Some d -> d.fix = "Use straight quotes, \" or ', around strings."
    | None -> false)
  &&
  match err "{{ caf\xc3\xa9 }}" with
  | Some d -> d.message = "\xc3\xa9 (U+00E9) is not part of a template expression."
  | None -> false

let%test "an argument or a map key given twice is an error" =
  err "{{ card(a=1, a=2) }}" <> None
  && err {|{{ {"k": 1, "k": 2} }}|} <> None
  && ok {|{{ card(a=1, b={"k": 1, "j": 2}) }}|} <> None

let%test "set and for bind fresh names only, each once; filter arguments may end with a comma" =
  err "{% set page = 1 %}" <> None
  && err "{% set none = 1 %}" <> None
  && err "{% for not in xs %}{% endfor %}" <> None
  && err "{% for loop in xs %}{% endfor %}" <> None
  && err "{% for x, x in m | items %}{% endfor %}" <> None
  && err "{% for x, in xs %}{% endfor %}" <> None
  && ok {|{{ t | replace("a", "b",) }}{% for k, v in m | items %}{% endfor %}|} <> None

let%test "deep nesting is a finding, not a stack overflow" =
  err ("{{ " ^ String.make 10_000 '(' ^ "1" ^ String.make 10_000 ')' ^ " }}") <> None
  && ok ("{{ " ^ String.make 50 '(' ^ "1" ^ String.make 50 ')' ^ " }}") <> None

let%test "deeply nested blocks are a finding" =
  let n = 1000 in
  let src =
    String.concat "" (List.init n (fun _ -> "{% if a %}"))
    ^ String.concat "" (List.init n (fun _ -> "{% endif %}"))
  in
  err src <> None

let%test "comparisons do not chain; minus binds before filters; deep not and minus are findings" =
  err "{{ a == b == c }}" <> None
  && err "{{ 1 < 2 < 3 }}" <> None
  && (match ok "{{ -x | length }}" with
    | Some [ Ast.Print { e = Filter { arg = { e = Neg _; _ }; _ }; _ } ] -> true
    | _ -> false)
  && err ("{{ " ^ String.concat "" (List.init 10_000 (fun _ -> "not ")) ^ "x }}") <> None
  && err ("{{ " ^ String.make 10_000 '-' ^ "1 }}") <> None

let%test "for and set bind names of one shape: snake_case" =
  (match err "{% for Item in page.xs %}{% endfor %}" with
    | Some d -> d.message = "\"Item\" is not a name to bind."
    | None -> false)
  && err "{% for k, V in page.m | items %}{% endfor %}" <> None
  && ok "{% for item_2, _v in page.m | items %}{% endfor %}" <> None
  && err "{% set Total = 1 %}" <> None

let%test "a long chain counts against the nesting limit, as nesting does" =
  let chain link n = "{{ x" ^ String.concat "" (List.init n (fun _ -> link)) ^ " }}" in
  List.for_all
    (fun link -> err (chain link 2_000) <> None && ok (chain link 100) <> None)
    [ ".a"; "[0]"; " | upper"; " ~ y"; " + 1"; " * 2" ]
  && List.for_all
       (fun op ->
         let cond n = "{% if a" ^ String.concat "" (List.init n (fun _ -> op)) ^ " %}{% endif %}" in
         err (cond 2_000) <> None && ok (cond 100) <> None)
       [ " or a"; " and a" ]

let%test "filter calls are checked against the filter's signature" =
  let msg s = match err s with Some d -> d.message | None -> "" in
  msg {|{{ page.posts | sort("t") }}|} = "sort takes no positional arguments."
  && msg {|{{ page.title | replace("a") }}|} = "replace takes 2 positional arguments, not 1."
  && msg {|{{ page.title | upper(1) }}|} = "upper takes no positional arguments."
  && msg {|{{ page.posts | map(attribute="t", attribute="t") }}|} = "attribute is given twice."
  && msg {|{{ page.posts | map }}|} = "map needs attribute=…."
  && msg {|{{ page.posts | sort(by="t") }}|} = "sort has no argument by."
  && msg {|{{ page.posts | selectattr("t", "eqq", "a") }}|}
     = {|selectattr tests with "eq" and a value, "defined" or "none".|}
  && (match err {|{{ page.posts | join(1, 2) }}|} with
    | Some d -> d.rule = Lfm_base.Rule.id Tmpl_rules.syntax && d.fix = {|Write join(", ").|}
    | None -> false)
  && ok {|{{ page.tags | sort(reverse=true, attribute="a") | join(", ") }}|} <> None
  && ok {|{{ xs | selectattr("a", "eq", 1) | rejectattr("b", "none") | map(attribute="c") }}|}
     <> None
