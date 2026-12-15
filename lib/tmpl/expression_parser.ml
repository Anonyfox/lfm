open Expression_tokens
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
