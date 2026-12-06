open Ast

exception Err of loc * string * string

let filters =
  [
    "lower";
    "upper";
    "trim";
    "replace";
    "length";
    "first";
    "last";
    "join";
    "reverse";
    "sort";
    "selectattr";
    "rejectattr";
    "map";
    "items";
    "tojson";
  ]

let tests = [ "defined"; "none"; "eq" ]

let method_fix = function
  | "upper" | "lower" | "strip" | "replace" | "items" | "join" ->
      fun m -> Printf.sprintf "Use the filter: x | %s." (if m = "strip" then "trim" else m)
  | _ -> fun _ -> "Methods are not in the subset; use one of the fifteen filters."

(* ── Expression tokens ── *)

type tok =
  | Name of string
  | Str_t of string
  | Int_t of int
  | Float_t of float
  | Op of string (* punctuation and operators *)
  | Eof

let lex_expr (base : loc) s =
  let n = String.length s in
  let toks = ref [] in
  let loc_at i =
    (* Columns advance by characters within the tag; tags never span lines in practice, but count them. *)
    let line = ref base.line and col = ref base.column in
    for k = 0 to i - 1 do
      if s.[k] = '\n' then (
        incr line;
        col := 1)
      else if Char.code s.[k] land 0xC0 <> 0x80 then incr col
    done;
    { line = !line; column = !col }
  in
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
                     raise (Err (loc_at i, "This integer is too large.", "Use a smaller number."))),
              loc_at i )
            :: !toks;
          go !j
      | ('"' | '\'') as q ->
          let b = Buffer.create 16 in
          let rec str j =
            if j >= n then
              raise
                (Err (loc_at i, "The string is not closed.", Printf.sprintf "Close it with %c." q))
            else if s.[j] = q then j + 1
            else if s.[j] = '\\' && j + 1 < n then (
              (match s.[j + 1] with
              | 'n' -> Buffer.add_char b '\n'
              | 't' -> Buffer.add_char b '\t'
              | c -> Buffer.add_char b c);
              str (j + 2))
            else (
              Buffer.add_char b s.[j];
              str (j + 1))
          in
          let j = str (i + 1) in
          toks := (Str_t (Buffer.contents b), loc_at i) :: !toks;
          go j
      | _ ->
          let two = if i + 1 < n then String.sub s i 2 else "" in
          let op, len =
            match two with
            | "==" | "!=" | "<=" | ">=" | "//" | "**" -> (two, 2)
            | _ -> (String.make 1 s.[i], 1)
          in
          (match op with
          | "/" | "//" ->
              raise
                (Err
                   ( loc_at i,
                     "Division is not in the subset.",
                     "Pages do not divide; put the computed value in config." ))
          | "**" ->
              raise
                (Err (loc_at i, "Powers are not in the subset.", "Put the computed value in config."))
          | "==" | "!=" | "<=" | ">=" | "<" | ">" | "(" | ")" | "[" | "]" | "{" | "}" | "," | ":"
          | "." | "|" | "~" | "+" | "-" | "*" | "%" | "=" ->
              ()
          | _ ->
              raise
                (Err
                   ( loc_at i,
                     Printf.sprintf "%S is not part of a template expression." op,
                     "Remove it." )));
          toks := (Op op, loc_at i) :: !toks;
          go (i + len)
  in
  go 0;
  Array.of_list (List.rev ((Eof, loc_at n) :: !toks))

(* ── Pratt parser over one tag's tokens ── *)

type p = { toks : (tok * loc) array; mutable k : int }

let peek p = fst p.toks.(p.k)
let ploc p = snd p.toks.(p.k)
let bump p = if p.k < Array.length p.toks - 1 then p.k <- p.k + 1
let fail p what fix = raise (Err (ploc p, what, fix))

let eat p o =
  if peek p = Op o then (
    bump p;
    true)
  else false

let expect p o =
  if not (eat p o) then fail p (Printf.sprintf "Expected %s here." o) (Printf.sprintf "Add %s." o)

let is_kw p w = peek p = Name w

let name p =
  match peek p with
  | Name x ->
      bump p;
      x
  | _ -> fail p "Expected a name here." "Write a name such as page.title."

let mk loc e = { e; loc }

let rec expr p = inline_if p

and inline_if p =
  let a = or_ p in
  if is_kw p "if" then (
    bump p;
    let cond = or_ p in
    if not (is_kw p "else") then fail p "An inline if needs its else." "Write: a if cond else b.";
    bump p;
    let else_ = inline_if p in
    mk a.loc (Cond { cond; then_ = a; else_ }))
  else a

and or_ p =
  let a = ref (and_ p) in
  while is_kw p "or" do
    bump p;
    let b = and_ p in
    a := mk !a.loc (Binop (Or, !a, b))
  done;
  !a

and and_ p =
  let a = ref (not_ p) in
  while is_kw p "and" do
    bump p;
    let b = not_ p in
    a := mk !a.loc (Binop (And, !a, b))
  done;
  !a

and not_ p =
  if is_kw p "not" then (
    let l = ploc p in
    bump p;
    mk l (Not (not_ p)))
  else compare_ p

and compare_ p =
  let a = ref (add p) in
  let rec loop () =
    let op =
      match peek p with
      | Op "==" -> Some Eq
      | Op "!=" -> Some Ne
      | Op "<" -> Some Lt
      | Op "<=" -> Some Le
      | Op ">" -> Some Gt
      | Op ">=" -> Some Ge
      | Name "in" -> Some In
      | Name "not" when match fst p.toks.(p.k + 1) with Name "in" -> true | _ -> false ->
          Some Not_in
      | _ -> None
    in
    match op with
    | Some o ->
        bump p;
        if o = Not_in then bump p;
        let b = add p in
        a := mk !a.loc (Binop (o, !a, b));
        loop ()
    | None -> ()
  in
  loop ();
  !a

and add p =
  let a = ref (concat p) in
  let rec loop () =
    match peek p with
    | Op "+" ->
        bump p;
        let b = concat p in
        a := mk !a.loc (Binop (Add, !a, b));
        loop ()
    | Op "-" ->
        bump p;
        let b = concat p in
        a := mk !a.loc (Binop (Sub, !a, b));
        loop ()
    | _ -> ()
  in
  loop ();
  !a

and concat p =
  let a = ref (mul p) in
  while peek p = Op "~" do
    bump p;
    let b = mul p in
    a := mk !a.loc (Binop (Concat, !a, b))
  done;
  !a

and mul p =
  let a = ref (unary p) in
  let rec loop () =
    match peek p with
    | Op "*" ->
        bump p;
        let b = unary p in
        a := mk !a.loc (Binop (Mul, !a, b));
        loop ()
    | Op "%" ->
        bump p;
        let b = unary p in
        a := mk !a.loc (Binop (Mod, !a, b));
        loop ()
    | _ -> ()
  in
  loop ();
  !a

and unary p =
  if peek p = Op "-" then (
    let l = ploc p in
    bump p;
    mk l (Neg (unary p)))
  else filters_and_tests p (postfix p (primary p))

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
      expect p "(";
      expect p ")";
      mk l Caller
  | Name x when fst p.toks.(p.k + 1) = Op "(" ->
      bump p;
      bump p;
      if
        x = "range" || x = "dict" || x = "lipsum" || x = "namespace" || x = "cycler" || x = "joiner"
      then
        raise
          (Err
             ( l,
               x ^ "() is not in the subset.",
               "Templates have no functions; loop over a config list instead." ));
      let kwargs = kwargs p in
      mk l (Call { name = x; kwargs })
  | Name x ->
      bump p;
      mk l (Var x)
  | Op "(" ->
      bump p;
      let e = expr p in
      expect p ")";
      e
  | Op "[" ->
      bump p;
      let items = ref [] in
      if not (eat p "]") then (
        items := [ expr p ];
        while eat p "," do
          if peek p <> Op "]" then items := expr p :: !items
        done;
        expect p "]");
      mk l (List (List.rev !items))
  | Op "{" ->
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
        expect p ":";
        items := (k, expr p) :: !items
      in
      if not (eat p "}") then (
        entry ();
        while eat p "," do
          if peek p <> Op "}" then entry ()
        done;
        expect p "}");
      mk l (Map (List.rev !items))
  | Eof -> fail p "Expected an expression." "Complete the expression."
  | Op o -> fail p (Printf.sprintf "Unexpected %s." o) "Check the expression."

and kwargs p =
  let acc = ref [] in
  if not (eat p ")") then (
    let one () =
      match (peek p, fst p.toks.(p.k + 1)) with
      | Name k, Op "=" ->
          bump p;
          bump p;
          acc := (k, expr p) :: !acc
      | _ -> fail p "Arguments must be named." "Write name=value: card(title=page.title)."
    in
    one ();
    while eat p "," do
      if peek p <> Op ")" then one ()
    done;
    expect p ")");
  List.rev !acc

and postfix p a =
  match peek p with
  | Op "." ->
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
      if peek p = Op "(" then
        raise
          (Err
             ( l,
               Printf.sprintf ".%s() is a method call, which the subset has no." field,
               method_fix field field ));
      postfix p (mk a.loc (Attr (a, field)))
  | Op "[" ->
      bump p;
      if eat p ":" then (
        let hi = if peek p = Op "]" then None else Some (expr p) in
        expect p "]";
        postfix p (mk a.loc (Slice (a, None, hi))))
      else
        let i = expr p in
        if eat p ":" then (
          let hi = if peek p = Op "]" then None else Some (expr p) in
          expect p "]";
          postfix p (mk a.loc (Slice (a, Some i, hi))))
        else (
          expect p "]";
          postfix p (mk a.loc (Index (a, i))))
  | Op "(" ->
      fail p "Only components are called."
        "Call a component by name with named arguments: card(title=…)."
  | _ -> a

and filters_and_tests p a =
  match peek p with
  | Op "|" ->
      bump p;
      let l = ploc p in
      let f = name p in
      if not (List.mem f filters) then
        raise
          (Err
             ( l,
               Printf.sprintf "%s is not one of the fifteen filters." f,
               match f with
               | "default" | "d" ->
                   "There are no defaults: every value is set in config, or guarded with is \
                    defined."
               | "safe" -> "Config text is always escaped; put markup in the HTML, not in config."
               | "escape" | "e" -> "Escaping is automatic; remove the filter."
               | "title" | "capitalize" -> "Write the text as it should appear in config."
               | _ -> "Use one of: " ^ String.concat ", " filters ^ "." ));
      let args, kwargs =
        if eat p "(" then (
          let args = ref [] and kw = ref [] in
          let one () =
            match (peek p, fst p.toks.(p.k + 1)) with
            | Name k, Op "=" ->
                bump p;
                bump p;
                kw := (k, expr p) :: !kw
            | _ -> args := expr p :: !args
          in
          if not (eat p ")") then (
            one ();
            while eat p "," do
              one ()
            done;
            expect p ")");
          (List.rev !args, List.rev !kw))
        else ([], [])
      in
      filters_and_tests p (mk a.loc (Filter { arg = a; name = f; args; kwargs }))
  | Name "is" ->
      bump p;
      let negated =
        if is_kw p "not" then (
          bump p;
          true)
        else false
      in
      let l = ploc p in
      let t = name p in
      if not (List.mem t tests) then
        raise
          (Err
             ( l,
               Printf.sprintf "%s is not a test in the subset." t,
               "Use is defined, is none or is eq." ));
      let args = if t = "eq" then [ unary p ] else [] in
      mk a.loc (Test { arg = a; name = t; negated; args })
  | _ -> a

(* and/or/not only where a condition is expected (5.4): elsewhere they would be hidden defaults. *)
let rec check_values ~cond (e : expr) =
  let v = check_values ~cond:false and c = check_values ~cond:true in
  match e.e with
  | Binop ((And | Or), a, b) ->
      if not cond then
        raise
          (Err
             ( e.loc,
               "and/or outside a condition return an operand: a hidden default.",
               "Write x if cond else y." ));
      c a;
      c b
  | Not a ->
      if not cond then
        raise
          (Err
             ( e.loc,
               "not is only for conditions.",
               "Use it inside {% if %} or an inline if's condition." ));
      c a
  | Binop (_, a, b) ->
      v a;
      v b
  | Cond { cond = k; then_; else_ } ->
      c k;
      v then_;
      v else_
  | Attr (a, _) | Neg a | Slice (a, None, None) -> v a
  | Index (a, i) ->
      v a;
      v i
  | Slice (a, x, y) ->
      v a;
      Option.iter v x;
      Option.iter v y
  | List l -> List.iter v l
  | Map l -> List.iter (fun (_, x) -> v x) l
  | Filter { arg; args; kwargs; _ } ->
      v arg;
      List.iter v args;
      List.iter (fun (_, x) -> v x) kwargs
  | Test { arg; args; _ } ->
      v arg;
      List.iter v args
  | Call { kwargs; _ } -> List.iter (fun (_, x) -> v x) kwargs
  | Str _ | Int _ | Float _ | Bool _ | None_ | Var _ | Caller -> ()

let parse_expr ~cond loc body =
  let p = { toks = lex_expr loc body; k = 0 } in
  let e = expr p in
  if peek p <> Eof then
    fail p "Unexpected text after the expression." "Remove it, or close the tag.";
  check_values ~cond e;
  e

(* ── Statements ── *)

let split_first body =
  let b = String.trim body in
  match String.index_opt b ' ' with
  | Some i -> (String.sub b 0 i, String.trim (String.sub b i (String.length b - i)))
  | None -> (b, "")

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

let parse ~file src =
  (* A UTF-8 byte order mark is not content. *)
  let src =
    if String.length src >= 3 && String.sub src 0 3 = "\xEF\xBB\xBF" then
      String.sub src 3 (String.length src - 3)
    else src
  in
  let to_diag (l : loc) what fix : Lfm_base.Diagnostic.t =
    {
      rule = Lfm_base.Rule_id.v "template.syntax";
      severity = Lfm_base.Severity.Error;
      location = Some { file; line = l.line; column = l.column };
      message = what;
      fix;
    }
  in
  match Lexer.tokens src with
  | exception Lexer.Error (l, w, f) -> Error (to_diag l w f)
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
      let rec nodes stops =
        let acc = ref [] in
        let rec loop () =
          match next () with
          | None -> (List.rev !acc, None)
          | Some (Lexer.Text (s, l)) ->
              acc := Text (s, l) :: !acc;
              loop ()
          | Some (Lexer.Tag { kind = Print; body; body_loc; _ }) ->
              acc := Print (parse_expr ~cond:false body_loc body) :: !acc;
              loop ()
          | Some (Lexer.Tag { kind = Stmt; body; loc; body_loc }) -> (
              let kw, rest = split_first body in
              if List.mem kw stops then (List.rev !acc, Some (kw, rest, loc, body_loc))
              else
                match kw with
                | "if" ->
                    acc := if_ loc body_loc rest :: !acc;
                    loop ()
                | "for" ->
                    acc := for_ loc body_loc rest :: !acc;
                    loop ()
                | "set" ->
                    acc := set_ loc body_loc rest :: !acc;
                    loop ()
                | "call" ->
                    acc := call_ loc body_loc rest :: !acc;
                    loop ()
                | _ when List.mem_assoc kw banned ->
                    raise
                      (Err
                         ( loc,
                           Printf.sprintf "{%% %s %%} is not in the subset." kw,
                           List.assoc kw banned ))
                | "elif" | "else" | "endif" | "endfor" | "endcall" ->
                    raise
                      (Err
                         ( loc,
                           Printf.sprintf "{%% %s %%} without its opening tag." kw,
                           "Remove it, or open the block it closes." ))
                | _ ->
                    raise
                      (Err
                         ( loc,
                           Printf.sprintf "Unknown statement %S." kw,
                           "Use if, for, set or call." )))
        in
        loop ()
      and if_ loc body_loc cond =
        let branches = ref [] and else_ = ref None in
        let rec go cond =
          let c = parse_expr ~cond:true body_loc cond in
          let body, stop = nodes [ "elif"; "else"; "endif" ] in
          branches := (c, body) :: !branches;
          match stop with
          | Some ("elif", rest, _, bl) ->
              ignore bl;
              go rest
          | Some ("else", _, _, _) -> (
              let body, stop = nodes [ "endif" ] in
              else_ := Some body;
              match stop with
              | Some _ -> ()
              | None -> raise (Err (loc, "{% if %} is never closed.", "Add {% endif %}.")))
          | Some _ -> ()
          | None -> raise (Err (loc, "{% if %} is never closed.", "Add {% endif %}."))
        in
        go cond;
        If { branches = List.rev !branches; else_ = !else_; loc }
      and for_ loc body_loc rest =
        let targets, iter =
          match String.index_opt rest ' ' with
          | None ->
              raise
                (Err (loc, "A for loop needs: for x in list.", "Write {% for x in page.items %}."))
          | Some _ ->
              let words = String.split_on_char ' ' rest |> List.filter (( <> ) "") in
              let rec split acc = function
                | "in" :: tl -> (List.rev acc, String.concat " " tl)
                | w :: tl -> split (w :: acc) tl
                | [] ->
                    raise
                      (Err
                         ( loc,
                           "A for loop needs: for x in list.",
                           "Write {% for x in page.items %}." ))
              in
              let names, iter = split [] words in
              let names =
                String.concat " " names |> String.split_on_char ',' |> List.map String.trim
                |> List.filter (( <> ) "")
              in
              (names, iter)
        in
        if targets = [] || List.length targets > 2 then
          raise
            (Err
               ( loc,
                 "A for loop binds one name, or two for k, v.",
                 "Write for x in … or for k, v in … | items." ));
        (* `for x in xs if cond` is not in the subset. *)
        let p = { toks = lex_expr body_loc iter; k = 0 } in
        (* The iterable has no inline if, so a trailing `if` is recognised as `for … if`. *)
        let it = or_ p in
        if is_kw p "if" then
          raise
            (Err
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
            | None -> raise (Err (loc, "{% for %} is never closed.", "Add {% endfor %}.")))
        | Some _ -> For { targets; iter = it; body; empty = None; loc }
        | None -> raise (Err (loc, "{% for %} is never closed.", "Add {% endfor %}."))
      and set_ loc body_loc rest =
        match String.index_opt rest '=' with
        | None -> raise (Err (loc, "Block set is not in the subset.", "Write {% set x = value %}."))
        | Some i ->
            let name = String.trim (String.sub rest 0 i) in
            if
              name = ""
              || not
                   (String.for_all
                      (function 'a' .. 'z' | '0' .. '9' | '_' -> true | _ -> false)
                      name)
            then
              raise
                (Err
                   ( loc,
                     Printf.sprintf "%S is not a name to set." name,
                     "Use a snake_case name: {% set total_price = … %}." ));
            Set
              {
                name;
                value =
                  parse_expr ~cond:false body_loc
                    (String.sub rest (i + 1) (String.length rest - i - 1));
                loc;
              }
      and call_ loc body_loc rest =
        let e = parse_expr ~cond:false body_loc rest in
        match e.e with
        | Call { name; kwargs } -> (
            let body, stop = nodes [ "endcall" ] in
            match stop with
            | Some _ -> Call_block { name; kwargs; body; loc }
            | None -> raise (Err (loc, "{% call %} is never closed.", "Add {% endcall %}.")))
        | _ ->
            raise
              (Err
                 ( loc,
                   "{% call %} needs a component call.",
                   "Write {% call card(title=…) %}…{% endcall %}." ))
      in
      match nodes [] with
      | ns, None -> Ok { file; nodes = ns }
      | _, Some (kw, _, loc, _) ->
          Error
            (to_diag loc
               (Printf.sprintf "{%% %s %%} without its opening tag." kw)
               "Remove it, or open the block it closes.")
      | exception Err (l, w, f) -> Error (to_diag l w f))

(* ── Tests ── *)

let ok s = match parse ~file:"t.html" s with Ok t -> Some t.nodes | Error _ -> None
let err s = match parse ~file:"t.html" s with Error d -> Some d | Ok _ -> None

let%test "precedence: filters bind tight, ~ below +, comparisons below" =
  match ok "{{ a ~ b | upper }}{% if x + 1 == 2 and not y %}z{% endif %}" with
  | Some
      [
        Print { e = Binop (Concat, { e = Var "a"; _ }, { e = Filter { name = "upper"; _ }; _ }); _ };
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
        For { targets = [ "k"; "v" ]; empty = Some [ Text ("-", _) ]; _ };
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
  | Some { location = Some { line = 2; column = 19; _ }; _ } -> true
  | _ -> false

let%prop "never raises on any input [budget 200ms: 100 random inputs]" =
 fun (s : string) ->
  ignore (parse ~file:"f" s);
  true
