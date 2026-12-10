(* The canonical form of a template (lfm fmt, section 7): every tag written one way, everything
   else kept byte for byte. Text, HTML and white space are the author's: in inline content white
   space is visible, so reflowing it could change the page. A tag is rewritten from its parse:
   - {{ expression }}, one space inside, the expression printed canonically (double quotes,
     spaces around operators and pipes, parentheses only where precedence needs them);
   - {% if … %}, {% elif … %}, {% else %}, {% for a, b in … %}, {% set x = … %},
     {% call c(k=v) %} and their end tags, one space inside;
   - {# comment #}, its text trimmed;
   - Python's True, False and None lowercased, which the parser asks for;
   - trim markers kept; {% raw %} blocks kept as written.
   The result is proven, not trusted: it must parse to the very tree the original parses to. *)
open Ast

(* ── Expressions ── *)

let binop = function
  | Eq -> "=="
  | Ne -> "!="
  | Lt -> "<"
  | Le -> "<="
  | Gt -> ">"
  | Ge -> ">="
  | In -> "in"
  | Not_in -> "not in"
  | Concat -> "~"
  | Add -> "+"
  | Sub -> "-"
  | Mul -> "*"
  | Mod -> "%"
  | And -> "and"
  | Or -> "or"

(* How tightly each form binds, as the parser's levels: inline if, or, and, not, comparison, + and
   -, ~, * and %, filters and tests, unary minus, then postfix and atoms. *)
let level e =
  match e.e with
  | Cond _ -> 0
  | Binop (Or, _, _) -> 1
  | Binop (And, _, _) -> 2
  | Not _ -> 3
  | Binop ((Eq | Ne | Lt | Le | Gt | Ge | In | Not_in), _, _) -> 4
  | Binop ((Add | Sub), _, _) -> 5
  | Binop (Concat, _, _) -> 6
  | Binop ((Mul | Mod), _, _) -> 7
  | Filter _ | Test _ -> 8
  | Neg _ -> 9
  | _ -> 10

(* A string literal, double-quoted, into [b]. *)
let add_string b s =
  Buffer.add_char b '"';
  String.iter
    (function
      | '"' -> Buffer.add_string b "\\\""
      | '\\' -> Buffer.add_string b "\\\\"
      | '\n' -> Buffer.add_string b "\\n"
      | '\t' -> Buffer.add_string b "\\t"
      | '\r' -> Buffer.add_string b "\\r"
      | c when Char.code c < 0x20 || Char.code c = 0x7f ->
          Buffer.add_string b (Printf.sprintf "\\x%02x" (Char.code c))
      | c -> Buffer.add_char b c)
    s;
  Buffer.add_char b '"'

(* The shortest digits.digits that reads back as the same float: the grammar has no exponent. *)
let float f =
  let rec go p =
    let s = Printf.sprintf "%.*f" p f in
    if p >= 20 || float_of_string s = f then s else go (p + 1)
  in
  go 1

let sep_list b f =
  List.iteri (fun i x ->
      if i > 0 then Buffer.add_string b ", ";
      f x)

(* Printed into one buffer: a long chain (a ~ b ~ … ~ z) costs its length, not its square. *)
let rec at b min e =
  if level e < min then (
    Buffer.add_char b '(';
    show b e;
    Buffer.add_char b ')')
  else show b e

and full b e = at b 0 e

(* A filter or test applies to a negation, a postfix form or another filter; never to a test, which
   ends its chain. *)
and operand b e =
  match e.e with
  | Test _ ->
      Buffer.add_char b '(';
      show b e;
      Buffer.add_char b ')'
  | _ -> at b 8 e

and kwarg b (k, v) =
  Buffer.add_string b k;
  Buffer.add_char b '=';
  full b v

(* A filter's arguments as the parser reads them back: keywords in one order, selectattr's test as
   its literal. *)
and filter_args b f =
  let s = Buffer.add_string b in
  let call parts =
    s "(";
    List.iteri
      (fun i p ->
        if i > 0 then s ", ";
        p ())
      parts;
    s ")"
  in
  let kw k = Option.map (fun v () -> kwarg b (k, v)) in
  match f with
  | Lower | Upper | Trim | Length | First | Last | Reverse | Items | Tojson | Join None -> ()
  | Replace (x, y) -> call [ (fun () -> full b x); (fun () -> full b y) ]
  | Join (Some x) | Batch x -> call [ (fun () -> full b x) ]
  | Map_attr x -> call [ (fun () -> kwarg b ("attribute", x)) ]
  | Sort { attribute; reverse; case_sensitive } -> (
      match
        List.filter_map Fun.id
          [ kw "attribute" attribute; kw "reverse" reverse; kw "case_sensitive" case_sensitive ]
      with
      | [] -> ()
      | parts -> call parts)
  | Select { field; test; _ } ->
      let lit x () = add_string b x in
      call
        ((fun () -> full b field)
        ::
        (match test with
        | Truthy -> []
        | Defined -> [ lit "defined" ]
        | Null -> [ lit "none" ]
        | Equals v -> [ lit "eq"; (fun () -> full b v) ]))

and show b e =
  let s = Buffer.add_string b in
  match e.e with
  | Str x -> add_string b x
  | Int i -> s (string_of_int i)
  | Float f -> s (float f)
  | Bool v -> s (if v then "true" else "false")
  | None_ -> s "none"
  | List l ->
      s "[";
      sep_list b (full b) l;
      s "]"
  | Map l ->
      s "{";
      sep_list b
        (fun (k, v) ->
          add_string b k;
          s ": ";
          full b v)
        l;
      s "}"
  | Var x -> s x
  | Attr (a, f) ->
      at b 10 a;
      s ".";
      s f
  | Index (a, i) ->
      at b 10 a;
      s "[";
      full b i;
      s "]"
  | Slice (a, x, y) ->
      at b 10 a;
      s "[";
      Option.iter (full b) x;
      s ":";
      Option.iter (full b) y;
      s "]"
  | Not a ->
      s "not ";
      at b 3 a
  | Neg a ->
      s "-";
      at b 9 a
  | Binop (op, x, y) ->
      let l, r =
        match op with
        | Or -> (1, 2)
        | And -> (2, 3)
        | Eq | Ne | Lt | Le | Gt | Ge | In | Not_in -> (5, 5)
        | Add | Sub -> (5, 6)
        | Concat -> (6, 7)
        | Mul | Mod -> (7, 8)
      in
      at b l x;
      s " ";
      s (binop op);
      s " ";
      at b r y
  | Cond { cond; then_; else_ } ->
      at b 1 then_;
      s " if ";
      at b 1 cond;
      s " else ";
      at b 0 else_
  | Filter { arg; filter } ->
      operand b arg;
      s " | ";
      s (filter_name filter);
      filter_args b filter
  | Test { arg; test; negated } -> (
      operand b arg;
      s " is ";
      if negated then s "not ";
      s (test_name test);
      match test with
      | Is_eq v ->
          s " ";
          at b 8 v
      | Is_defined | Is_none -> ())
  | Call { name; kwargs } ->
      s name;
      s "(";
      sep_list b (kwarg b) kwargs;
      s ")"
  | Fn { name; args; kwargs } ->
      s name;
      s "(";
      sep_list b
        (function `Pos e -> full b e | `Named kv -> kwarg b kv)
        (List.map (fun e -> `Pos e) args @ List.map (fun kv -> `Named kv) kwargs);
      s ")"
  | Caller -> s "caller()"

let expr e =
  let b = Buffer.create 64 in
  full b e;
  Buffer.contents b

let at_level min e =
  let b = Buffer.create 64 in
  at b min e;
  Buffer.contents b

(* ── Tags ── *)

(* Python's True, False and None, lowercased outside string literals. *)
let lower_python body =
  let n = String.length body in
  let b = Buffer.create n in
  let ident c = match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false in
  let rec go i quote =
    if i < n then
      let c = body.[i] in
      match quote with
      | Some q ->
          Buffer.add_char b c;
          if c = '\\' && i + 1 < n then (
            Buffer.add_char b body.[i + 1];
            go (i + 2) quote)
          else go (i + 1) (if c = q then None else quote)
      | None when c = '"' || c = '\'' ->
          Buffer.add_char b c;
          go (i + 1) (Some c)
      | None when ident c && (i = 0 || not (ident body.[i - 1])) ->
          let j = ref i in
          while !j < n && ident body.[!j] do
            incr j
          done;
          let w = String.sub body i (!j - i) in
          Buffer.add_string b
            (match w with "True" | "False" | "None" -> String.lowercase_ascii w | _ -> w);
          go !j None
      | None ->
          Buffer.add_char b c;
          go (i + 1) None
  in
  go 0 None;
  Buffer.contents b

exception Unformattable of string

let parse_expr body =
  match Parser.expression body with Ok e -> e | Error why -> raise (Unformattable why)

let words s =
  List.filter (( <> ) "")
    (String.split_on_char ' ' (String.map (fun c -> if Lfm_base.Text.is_space c then ' ' else c) s))

(* A statement's body, canonical. *)
let statement body =
  let body = String.trim body in
  let kw, rest =
    match
      String.index_from_opt
        (String.map (fun c -> if Lfm_base.Text.is_space c then ' ' else c) body)
        0 ' '
    with
    | Some i -> (String.sub body 0 i, String.trim (String.sub body i (String.length body - i)))
    | None -> (body, "")
  in
  match kw with
  | "if" | "elif" -> kw ^ " " ^ expr (parse_expr rest)
  | ("else" | "endif" | "endfor" | "endcall") when rest = "" -> kw
  | "set" -> (
      match String.index_opt rest '=' with
      | Some i ->
          "set "
          ^ String.trim (String.sub rest 0 i)
          ^ " = "
          ^ expr (parse_expr (String.sub rest (i + 1) (String.length rest - i - 1)))
      | None -> raise (Unformattable "a set without a value"))
  | "call" -> "call " ^ expr (parse_expr rest)
  | "for" ->
      (* The names come first and none is "in": the first word "in" ends them. *)
      let rec split before = function
        | "in" :: after -> (List.rev before, after)
        | w :: after -> split (w :: before) after
        | [] -> raise (Unformattable "a for without in")
      in
      let names, _ = split [] (words rest) in
      let names = String.concat "" names in
      let targets = List.filter (( <> ) "") (String.split_on_char ',' names) in
      (* The iterable is everything after that "in", as written. *)
      let rec from_in i =
        if i + 2 > String.length rest then raise (Unformattable "a for without in")
        else if
          String.sub rest i 2 = "in"
          && (i = 0 || Lfm_base.Text.is_space rest.[i - 1] || rest.[i - 1] = ',')
          && (i + 2 = String.length rest
             || Lfm_base.Text.is_space rest.[i + 2]
             || rest.[i + 2] = '('
             || rest.[i + 2] = '[')
        then String.sub rest (i + 2) (String.length rest - i - 2)
        else from_in (i + 1)
      in
      "for " ^ String.concat ", " targets ^ " in " ^ at_level 1 (parse_expr (from_in 0))
  | _ -> raise (Unformattable ("an unknown statement " ^ kw))

(* ── Templates ── *)

(* The template with every tag canonical, or the reason it cannot be: a tag that does not parse.
   Not [canonical]: only Python's literals lowercased, every tag otherwise as written. Where tags
   and raw blocks are is the lexer's to say, as it says it for the parser. *)
let rewrite ~canonical src =
  let spans =
    match Lexer.spans src with
    | spans -> spans
    | exception Problem (_, why, _) -> raise (Unformattable why)
  in
  let b = Buffer.create (String.length src + 64) in
  let from =
    List.fold_left
      (fun i (sp : Lexer.span) ->
        (* Text between tags, and raw blocks whole, are copied as written. *)
        Buffer.add_substring b src i (sp.start - i);
        (if sp.raw <> None then Buffer.add_substring b src sp.start (sp.stop - sp.start)
         else
           let opener = sp.opener in
           let close = match opener with '{' -> '}' | '%' -> '%' | _ -> '#' in
           let body = String.sub src sp.body_start (sp.body_stop - sp.body_start) in
           let l = if sp.trim_before then "-" else "" and r = if sp.trim_after then "-" else "" in
           let tag inside = Printf.sprintf "{%c%s %s %s%c}" opener l inside r close in
           Buffer.add_string b
             (if not canonical then
                Printf.sprintf "{%c%s%s%s%c}" opener l
                  (if opener = '#' then body else lower_python body)
                  r close
              else
                match opener with
                | '#' ->
                    if String.trim body = "" then Printf.sprintf "{#%s#}" (l ^ r)
                    else tag (String.trim body)
                | '{' -> tag (expr (parse_expr (lower_python body)))
                | _ -> tag (statement (lower_python body))));
        sp.stop)
      0 spans
  in
  Buffer.add_substring b src from (String.length src - from);
  Buffer.contents b

(* Whether [src] is in canonical form already, without the proof: what compile asks of every
   template. A template that does not parse is not judged here; its own findings say why. *)
let formatted src =
  let src = Lfm_base.Text.strip_bom src in
  match rewrite ~canonical:true src with out -> out = src | exception Unformattable _ -> true

(* ── Proof ── *)

let no_loc = { line = 0; column = 0 }
let rec strip_expr e = { (Ast.map_children strip_expr e) with loc = no_loc }

let rec strip nodes =
  List.map
    (function
      | Text (t, _) -> Text (t, no_loc)
      | Print e -> Print (strip_expr e)
      | If { branches; else_; _ } ->
          If
            {
              branches = List.map (fun (c, ns) -> (strip_expr c, strip ns)) branches;
              else_ = Option.map strip else_;
              loc = no_loc;
            }
      | For f ->
          For
            {
              f with
              iter = strip_expr f.iter;
              body = strip f.body;
              empty = Option.map strip f.empty;
              loc = no_loc;
            }
      | Set s -> Set { s with value = strip_expr s.value; loc = no_loc }
      | Call_block c ->
          Call_block
            {
              c with
              kwargs = List.map (fun (k, v) -> (k, strip_expr v)) c.kwargs;
              body = strip c.body;
              loc = no_loc;
            })
    nodes

(* The canonical form of [src], proven to parse to what [src] parses to once Python's literals are
   lowercased; an error says why there is none: the template does not parse. *)
let template ~file src =
  let src = Lfm_base.Text.strip_bom src in
  match (rewrite ~canonical:true src, rewrite ~canonical:false src) with
  | exception Unformattable why -> Error why
  | out, accepted -> (
      (* The original as the parser accepts it: its Python literals lowercased, nothing else. *)
      match (Parser.parse ~file accepted, Parser.parse ~file out) with
      | Ok a, Ok b when strip a.nodes = strip b.nodes -> Ok out
      | Ok _, Ok _ -> Error "lfm's formatter would change what the template means: an lfm bug"
      | Error d, _ -> Error d.message
      | Ok _, Error d -> Error ("lfm's formatter wrote a template that does not parse: " ^ d.message)
      )

(* ── Tests ── *)

let%fixture fmt s = match template ~file:"t.html" s with Ok o -> o | Error e -> "ERROR: " ^ e

let%test "tags are written one way; text and white space stay as they are" =
  fmt "<p class=x>\n  {{x|upper}}   {%if a==1 and not b%}y{%elif c%}z{%else%}w{%endif%}\n</p>"
  = "<p class=x>\n\
    \  {{ x | upper }}   {% if a == 1 and not b %}y{% elif c %}z{% else %}w{% endif %}\n\
     </p>"
  && fmt "{%for k,v in m|items%}{{k~':'~v}}{%endfor%}"
     = {|{% for k, v in m | items %}{{ k ~ ":" ~ v }}{% endfor %}|}
  && fmt "{%set total=a+b*2%}{%call card(title='T',href=p.url)%}x{%endcall%}"
     = {|{% set total = a + b * 2 %}{% call card(title="T", href=p.url) %}x{% endcall %}|}
  && fmt "{#   a note  #}{{- x -}}  {%- if y -%} z {%- endif -%}"
     = "{# a note #}{{- x -}}  {%- if y -%} z {%- endif -%}"

let%test "Python's literals are lowercased; parentheses stay only where precedence needs them" =
  fmt "{{ x if True else None }}{% if (a or b) and c %}1{% endif %}{{ (a ~ b) | upper }}"
  = "{{ x if true else none }}{% if (a or b) and c %}1{% endif %}{{ (a ~ b) | upper }}"
  && fmt "{{ ((a)) }}{{ a ~ (b ~ c) }}{{ (a ~ b) ~ c }}{{ -x | length }}{{ 'it\\'s' }}"
     = {|{{ a }}{{ a ~ (b ~ c) }}{{ a ~ b ~ c }}{{ -x | length }}{{ "it's" }}|}

let%test "raw blocks stay as written; a template that does not parse is not formatted" =
  fmt "{% raw %}{{x|upper}}{%if%}{% endraw %}{{y}}"
  = "{% raw %}{{x|upper}}{%if%}{% endraw %}{{ y }}"
  && String.starts_with ~prefix:"ERROR" (fmt "{% if x %}")
  && String.starts_with ~prefix:"ERROR" (fmt "{{ x | nope }}")

let%prop
    "every template that parses formats, to a fixed point that means the same [budget 300ms: 500 \
     generated templates]" =
  Fennec_hunt_prop.forall ~count:500 Lfm_testkit.template_gen (fun s ->
      match Parser.parse ~file:"t.html" s with
      | Error _ -> true
      | Ok _ -> (
          match template ~file:"t.html" s with
          | Ok out -> template ~file:"t.html" out = Ok out
          | Error _ -> false))

(* Random expressions over every form and precedence level; a comparison is never the left side of
   another, which the grammar refuses however it is written. *)
let%fixture expr_gen () =
  let open Fennec_hunt_prop.Gen in
  let mk e = { e; loc = no_loc } in
  let name = oneof_list [ "a"; "b"; "page"; "item_2"; "x" ] in
  let str =
    oneof_list [ ""; "a b"; "it's"; {|say "hi"|}; "back\\slash"; "line\nbreak"; "ü€"; "}}" ]
  in
  let compare_op = oneof_list [ Eq; Ne; Lt; Le; Gt; Ge; In; Not_in ] in
  let other_op = oneof_list [ Concat; Add; Sub; Mul; Mod; And; Or ] in
  let is_compare e =
    match e.e with Binop ((Eq | Ne | Lt | Le | Gt | Ge | In | Not_in), _, _) -> true | _ -> false
  in
  fix
    (fun self depth ->
      let leaf =
        oneof
          [
            map (fun s -> mk (Str s)) str;
            map (fun i -> mk (Int i)) (int_range 0 1000);
            map (fun f -> mk (Float (float_of_int f /. 8.))) (int_range 1 99);
            map (fun b -> mk (Bool b)) bool;
            return (mk None_);
            map (fun x -> mk (Var x)) name;
            return (mk Caller);
          ]
      in
      if depth = 0 then leaf
      else
        let sub = self (depth - 1) in
        (* Operators, filters and tests weigh most: their precedence is what printing gets wrong. *)
        oneof_weighted
          [
            (2, leaf);
            (12, map3 (fun o a b -> mk (Binop (o, a, b))) other_op sub sub);
            ( 4,
              map3
                (fun o a b -> mk (Binop (o, (if is_compare a then mk (List [ a ]) else a), b)))
                compare_op sub sub );
            (3, map2 (fun a neg -> mk (Test { arg = a; test = Is_defined; negated = neg })) sub bool);
            (3, map (fun a -> mk (Filter { arg = a; filter = Upper })) sub);
            (2, map (fun a -> mk (Neg a)) sub);
            (2, map (fun a -> mk (Not a)) sub);
            (2, map3 (fun c t e -> mk (Cond { cond = c; then_ = t; else_ = e })) sub sub sub);
            ( 8,
              oneof
                [
                  leaf;
                  map2 (fun a f -> mk (Attr (a, f))) sub name;
                  map2 (fun a i -> mk (Index (a, i))) sub sub;
                  map3 (fun a x y -> mk (Slice (a, x, y))) sub (option sub) (option sub);
                  map (fun a -> mk (Not a)) sub;
                  map (fun a -> mk (Neg a)) sub;
                  map3
                    (fun o a b -> mk (Binop (o, (if is_compare a then mk (List [ a ]) else a), b)))
                    compare_op sub sub;
                  map3 (fun o a b -> mk (Binop (o, a, b))) other_op sub sub;
                  map3 (fun c t e -> mk (Cond { cond = c; then_ = t; else_ = e })) sub sub sub;
                  map2 (fun a x -> mk (Filter { arg = a; filter = Join x })) sub (option sub);
                  map3 (fun a x y -> mk (Filter { arg = a; filter = Replace (x, y) })) sub sub sub;
                  map2 (fun a x -> mk (Filter { arg = a; filter = Map_attr x })) sub sub;
                  map2 (fun a x -> mk (Filter { arg = a; filter = Batch x })) sub sub;
                  map3
                    (fun a b k ->
                      mk
                        (Fn
                           {
                             name = "sudoku";
                             args = a;
                             kwargs = (if k then [ ("seed", b) ] else []);
                           }))
                    (list_size (int_range 0 2) sub)
                    sub bool;
                  map3
                    (fun a x (y, z) ->
                      mk
                        (Filter
                           {
                             arg = a;
                             filter = Sort { attribute = x; reverse = y; case_sensitive = z };
                           }))
                    sub (option sub)
                    (pair (option sub) (option sub));
                  map3
                    (fun a (reject, field) t ->
                      mk (Filter { arg = a; filter = Select { reject; field; test = t } }))
                    sub (pair bool sub)
                    (oneof
                       [ return Truthy; return Defined; return Null; map (fun v -> Equals v) sub ]);
                  map3
                    (fun a neg v -> mk (Test { arg = a; test = Is_eq v; negated = neg }))
                    sub bool sub;
                  map2
                    (fun a neg -> mk (Test { arg = a; test = Is_defined; negated = neg }))
                    sub bool;
                  map (fun l -> mk (List l)) (list_size (int_range 0 3) sub);
                  map2 (fun a b -> mk (Map [ ("k", a); ("v", b) ])) sub sub;
                  map2
                    (fun a b -> mk (Call { name = "card"; kwargs = [ ("title", a); ("href", b) ] }))
                    sub sub;
                ] );
          ])
    4

let%prop "an expression printed canonically parses back to itself [budget 300ms: 1000 expressions]"
    =
  Fennec_hunt_prop.forall ~count:1000 (expr_gen ()) (fun e ->
      match Parser.expression (expr e) with
      | Ok back -> strip_expr back = strip_expr e
      | Error _ -> false)

let%prop "never raises on any input [budget 200ms: 100 random inputs]" =
 fun (s : string) ->
  ignore (template ~file:"f" s);
  ignore (formatted s);
  true

let%test "a raw block full of openers formats in linear time [budget 50ms: 50 000 openers]" =
  let body = String.concat "" (List.init 50_000 (fun _ -> "{%x")) in
  let src = "{{x}}{%- raw -%} " ^ body ^ " %}{% endraw %}" in
  (not (formatted src))
  && fmt src = "{{ x }}{%- raw -%} " ^ body ^ " %}{% endraw %}"
  && fmt "{# x\n#}{%raw%}{{a}}{%-endraw-%} b" = "{# x #}{%raw%}{{a}}{%-endraw-%} b"
