open Ast
module V = Value
open Lfm_base

type component = { template : Ast.template; uses_caller : bool }
type env = { globals : (string * V.t) list; components : (string * component) list; site : V.t }

exception Fail of string * loc * string * string (* rule, where, what, fix *)

let fail rule loc what fix = raise (Fail (rule, loc, what, fix))

let escape_html s =
  if not (String.exists (function '&' | '<' | '>' | '"' | '\'' -> true | _ -> false) s) then s
  else
    let b = Buffer.create (String.length s + 16) in
    String.iter
      (function
        | '&' -> Buffer.add_string b "&amp;"
        | '<' -> Buffer.add_string b "&lt;"
        | '>' -> Buffer.add_string b "&gt;"
        | '"' -> Buffer.add_string b "&#34;"
        | '\'' -> Buffer.add_string b "&#39;"
        | c -> Buffer.add_char b c)
      s;
    Buffer.contents b

(* The dotted text of an access path, for messages: page.hero.src *)
let rec path_text e =
  match e.e with
  | Var x -> x
  | Attr (a, f) -> path_text a ^ "." ^ f
  | Index (a, { e = Str k; _ }) -> path_text a ^ "[\"" ^ k ^ "\"]"
  | Index (a, { e = Int i; _ }) -> path_text a ^ "[" ^ string_of_int i ^ "]"
  | _ -> "the value"

type scope = { vars : (string, V.t) Hashtbl.t; parent : scope option }

let rec lookup sc x =
  match Hashtbl.find_opt sc.vars x with
  | Some v -> Some v
  | None -> Option.bind sc.parent (fun p -> lookup p x)

let num_op loc op a b =
  match (a, b) with
  | V.Int x, V.Int y -> (
      match op with
      | Add -> V.Int (x + y)
      | Sub -> V.Int (x - y)
      | Mul -> V.Int (x * y)
      | Mod ->
          if y = 0 then fail "template.render" loc "Modulo by zero." "Check the divisor."
          else V.Int (x mod y)
      | _ -> assert false)
  | (V.Int _ | V.Float _), (V.Int _ | V.Float _) ->
      let f = function V.Int i -> float_of_int i | V.Float f -> f | _ -> 0. in
      let x = f a and y = f b in
      V.Float
        (match op with
        | Add -> x +. y
        | Sub -> x -. y
        | Mul -> x *. y
        | Mod -> Float.rem x y
        | _ -> assert false)
  | V.Str _, V.Str _ when op = Add ->
      fail "template.render" loc "+ does not join strings." "Use ~ to join strings."
  | _ ->
      fail "template.render" loc
        (Printf.sprintf "Arithmetic needs numbers, not %s and %s." (V.kind a) (V.kind b))
        "Use numbers from config."

let compare_values loc a b =
  match (a, b) with
  | (V.Int _ | V.Float _), (V.Int _ | V.Float _) ->
      let f = function V.Int i -> float_of_int i | V.Float f -> f | _ -> 0. in
      compare (f a) (f b)
  | V.Str x, V.Str y -> compare x y
  | _ ->
      fail "template.render" loc
        (Printf.sprintf "Cannot order %s and %s." (V.kind a) (V.kind b))
        "Compare numbers with numbers, strings with strings."

let rec equal a b =
  match (a, b) with
  | V.Int x, V.Float y | V.Float y, V.Int x -> float_of_int x = y
  | V.List x, V.List y -> List.length x = List.length y && List.for_all2 equal x y
  | V.Map x, V.Map y ->
      List.length x = List.length y
      && List.for_all
           (fun (k, v) -> match List.assoc_opt k y with Some w -> equal v w | None -> false)
           x
  | V.Markup x, V.Str y | V.Str x, V.Markup y -> x = y
  | _ -> a = b

let attr_of loc v name =
  match v with
  | V.Map m -> List.assoc_opt name m
  | _ ->
      fail "template.render" loc
        (Printf.sprintf "%s has no fields; .%s needs a map." (V.kind v) name)
        "Read fields of maps only."

let rec eval env sc (e : expr) : V.t =
  let ev = eval env sc in
  match e.e with
  | Str s -> V.Str s
  | Int i -> V.Int i
  | Float f -> V.Float f
  | Bool b -> V.Bool b
  | None_ -> V.None_
  | List l -> V.List (List.map ev l)
  | Map l -> V.Map (List.map (fun (k, x) -> (k, ev x)) l)
  | Var x -> (
      match lookup sc x with
      | Some v -> v
      | None -> (
          match List.assoc_opt x env.globals with
          | Some v -> v
          | None ->
              fail "template.bindings" e.loc
                (Printf.sprintf "%s is not defined here." x)
                "Use page or site, a loop variable, or a name set with {% set %}."))
  | Attr (a, f) -> (
      let base = ev a in
      match attr_of e.loc base f with
      | Some v -> v
      | None ->
          let keys = match base with V.Map m -> List.map fst m | _ -> [] in
          let fix =
            match Fuzzy.closest f keys with
            | Some k ->
                Printf.sprintf
                  "Did you mean %s? Otherwise add %S to the config, or guard it with is defined."
                  (path_text a ^ "." ^ k)
                  f
            | None ->
                Printf.sprintf "Add %S to the config, or guard it with {%% if %s is defined %%}." f
                  (path_text e)
          in
          fail "template.bindings" e.loc (Printf.sprintf "%s is not set." (path_text e)) fix)
  | Index (a, i) -> (
      match (ev a, ev i) with
      | V.List l, V.Int n -> (
          let n = if n < 0 then List.length l + n else n in
          match List.nth_opt l n with
          | Some v -> v
          | None ->
              fail "template.bindings" e.loc
                (Printf.sprintf "%s is out of range." (path_text e))
                "Check the list's length first.")
      | (V.Map _ as m), V.Str k -> (
          match attr_of e.loc m k with
          | Some v -> v
          | None ->
              fail "template.bindings" e.loc
                (Printf.sprintf "%s is not set." (path_text e))
                (Printf.sprintf "Add %S to the config." k))
      | b, k ->
          fail "template.render" e.loc
            (Printf.sprintf "Cannot index %s with %s." (V.kind b) (V.kind k))
            "Index lists with integers and maps with strings.")
  | Slice (a, lo, hi) -> (
      let idx d = function
        | None -> d
        | Some x -> (
            match ev x with
            | V.Int i -> i
            | v ->
                fail "template.render" e.loc
                  ("A slice bound must be an integer, not " ^ V.kind v ^ ".")
                  "Use an integer.")
      in
      let sub n l h =
        let norm i = max 0 (min n (if i < 0 then n + i else i)) in
        let l = norm l and h = norm h in
        (l, max l h)
      in
      match ev a with
      | V.List l ->
          let n = List.length l in
          let a, b = sub n (idx 0 lo) (idx n hi) in
          V.List (List.filteri (fun i _ -> i >= a && i < b) l)
      | V.Str s ->
          let n = String.length s in
          let a, b = sub n (idx 0 lo) (idx n hi) in
          V.Str (String.sub s a (b - a))
      | v ->
          fail "template.render" e.loc ("Cannot slice " ^ V.kind v ^ ".") "Slice lists or strings.")
  | Not a -> V.Bool (not (V.truthy (ev a)))
  | Neg a -> (
      match ev a with
      | V.Int i -> V.Int (-i)
      | V.Float f -> V.Float (-.f)
      | v -> fail "template.render" e.loc ("Cannot negate " ^ V.kind v ^ ".") "Use a number.")
  | Binop (And, a, b) -> V.Bool (V.truthy (ev a) && V.truthy (ev b))
  | Binop (Or, a, b) -> V.Bool (V.truthy (ev a) || V.truthy (ev b))
  | Binop (Concat, a, b) -> (
      match (ev a, ev b) with
      | (V.Str x | V.Markup x), (V.Str y | V.Markup y) -> V.Str (x ^ y)
      | x, y ->
          fail "template.render" e.loc
            (Printf.sprintf "~ joins strings, not %s and %s." (V.kind x) (V.kind y))
            "Keep numbers apart: {{ a }} {{ b }}, or store the text in config.")
  | Binop (((Add | Sub | Mul | Mod) as op), a, b) -> num_op e.loc op (ev a) (ev b)
  | Binop (Eq, a, b) -> V.Bool (equal (ev a) (ev b))
  | Binop (Ne, a, b) -> V.Bool (not (equal (ev a) (ev b)))
  | Binop (((Lt | Le | Gt | Ge) as op), a, b) ->
      let c = compare_values e.loc (ev a) (ev b) in
      V.Bool (match op with Lt -> c < 0 | Le -> c <= 0 | Gt -> c > 0 | _ -> c >= 0)
  | Binop (((In | Not_in) as op), a, b) ->
      let x = ev a in
      let r =
        match ev b with
        | V.List l -> List.exists (equal x) l
        | V.Map m -> ( match x with V.Str k -> List.mem_assoc k m | _ -> false)
        | V.Str s -> (
            match x with
            | V.Str sub ->
                let n = String.length s and m = String.length sub in
                let rec f i = i + m <= n && (String.sub s i m = sub || f (i + 1)) in
                f 0
            | _ -> false)
        | v ->
            fail "template.render" e.loc
              ("in needs a list, map or string, not " ^ V.kind v ^ ".")
              "Check the right-hand side."
      in
      V.Bool (if op = In then r else not r)
  | Cond { cond; then_; else_ } -> if V.truthy (ev cond) then ev then_ else ev else_
  | Test { arg; name; negated; args } ->
      let r =
        match name with
        | "defined" -> (
            match eval env sc arg with
            | _ -> true
            | exception Fail ("template.bindings", _, _, _) -> false)
        | "none" -> ev arg = V.None_
        | _ -> equal (ev arg) (match args with [ a ] -> ev a | _ -> V.None_)
      in
      V.Bool (if negated then not r else r)
  | Filter { arg; name; args; kwargs } ->
      filter env sc e.loc name (ev arg) (List.map ev args)
        (List.map (fun (k, x) -> (k, ev x)) kwargs)
  | Call { name; kwargs } -> V.Markup (call env sc e.loc name kwargs None)
  | Caller -> (
      match lookup sc "caller" with
      | Some v -> v
      | None ->
          fail "template.render" e.loc "caller() outside a component called with {% call %}."
            "Call the component with {% call %}…{% endcall %}.")

and filter env sc loc name v args kwargs =
  let bad what =
    fail "template.render" loc
      (Printf.sprintf "%s needs %s, not %s." name what (V.kind v))
      "Check the value's type in config."
  in
  let attr_key x k = match x with V.Map m -> List.assoc_opt k m | _ -> None in
  let str_arg i =
    match List.nth_opt args i with
    | Some (V.Str s) -> s
    | _ ->
        fail "template.render" loc
          (Printf.sprintf "%s needs a string argument." name)
          "Pass a string."
  in
  ignore sc;
  ignore env;
  match (name, v) with
  | "lower", V.Str s -> V.Str (String.lowercase_ascii s)
  | "upper", V.Str s -> V.Str (String.uppercase_ascii s)
  | "trim", V.Str s -> V.Str (String.trim s)
  | "replace", V.Str s ->
      let o = str_arg 0 and n = str_arg 1 in
      if o = "" then V.Str s
      else
        let b = Buffer.create (String.length s) in
        let lo = String.length o in
        let rec go i =
          if i > String.length s - lo then Buffer.add_substring b s i (String.length s - i)
          else if String.sub s i lo = o then (
            Buffer.add_string b n;
            go (i + lo))
          else (
            Buffer.add_char b s.[i];
            go (i + 1))
        in
        go 0;
        V.Str (Buffer.contents b)
  | ("lower" | "upper" | "trim" | "replace"), _ -> bad "a string"
  | "length", V.List l -> V.Int (List.length l)
  | "length", V.Map m -> V.Int (List.length m)
  | "length", V.Str s -> V.Int (String.length s)
  | "first", V.List (x :: _) -> x
  | "last", V.List (_ :: _ as l) -> List.nth l (List.length l - 1)
  | ("first" | "last"), V.List [] ->
      fail "template.render" loc (name ^ " of an empty list.") "Check {% if xs %} first."
  | "join", V.List l ->
      let sep = match args with [] -> "" | _ -> str_arg 0 in
      V.Str
        (String.concat sep
           (List.map
              (function
                | V.Str s | V.Markup s -> s
                | V.Int i -> string_of_int i
                | V.Float f -> V.float_text f
                | x ->
                    fail "template.render" loc
                      ("join cannot print " ^ V.kind x ^ ".")
                      "Join strings and numbers only.")
              l))
  | "reverse", V.List l -> V.List (List.rev l)
  | "reverse", V.Str s ->
      V.Str (String.init (String.length s) (fun i -> s.[String.length s - 1 - i]))
  | "sort", V.List l ->
      let key x =
        match List.assoc_opt "attribute" kwargs with
        | Some (V.Str a) -> (
            match attr_key x a with
            | Some y -> y
            | None ->
                fail "template.bindings" loc
                  ("An item has no " ^ a ^ ".")
                  "Give every item the field.")
        | _ -> x
      in
      V.List (List.stable_sort (fun a b -> compare_values loc (key a) (key b)) l)
  | ("selectattr" | "rejectattr"), V.List l ->
      let a = str_arg 0 in
      let keep x =
        let field = attr_key x a in
        let r =
          match args with
          | [ _ ] -> ( match field with Some f -> V.truthy f | None -> false)
          | [ _; V.Str "eq"; w ] -> ( match field with Some f -> equal f w | None -> false)
          | [ _; V.Str "defined" ] -> field <> None
          | [ _; V.Str "none" ] -> field = Some V.None_
          | _ ->
              fail "template.render" loc
                (name ^ " takes (attribute), or (attribute, \"eq\", value).")
                "Write selectattr(\"draft\") or selectattr(\"category\", \"eq\", \"essays\")."
        in
        if name = "selectattr" then r else not r
      in
      V.List (List.filter keep l)
  | "map", V.List l -> (
      match List.assoc_opt "attribute" kwargs with
      | Some (V.Str a) ->
          V.List
            (List.map
               (fun x ->
                 match attr_key x a with
                 | Some y -> y
                 | None ->
                     fail "template.bindings" loc
                       ("An item has no " ^ a ^ ".")
                       "Give every item the field.")
               l)
      | _ -> fail "template.render" loc "map needs attribute=…." "Write map(attribute=\"name\").")
  | "items", V.Map m -> V.List (List.map (fun (k, x) -> V.List [ V.Str k; x ]) m)
  | "tojson", _ ->
      let rec j : V.t -> Json.t = function
        | V.Str s | V.Markup s -> `String s
        | V.Int i -> `Int i
        | V.Float f -> `Float f
        | V.Bool b -> `Bool b
        | V.None_ -> `Null
        | V.List l -> `List (List.map j l)
        | V.Map m -> `Assoc (List.map (fun (k, x) -> (k, j x)) m)
      in
      (* Safe inside HTML: no character that ends a tag or an attribute survives (5.5). *)
      let s = Json.to_string (j v) in
      let b = Buffer.create (String.length s) in
      String.iter
        (function
          | '<' -> Buffer.add_string b "\\u003c"
          | '>' -> Buffer.add_string b "\\u003e"
          | '&' -> Buffer.add_string b "\\u0026"
          | '\'' -> Buffer.add_string b "\\u0027"
          | c -> Buffer.add_char b c)
        s;
      V.Str (Buffer.contents b)
  | ("length" | "first" | "last" | "join" | "sort" | "selectattr" | "rejectattr" | "map"), _ ->
      bad "a list"
  | "reverse", _ -> bad "a list or a string"
  | "items", _ -> bad "a map"
  | _ ->
      fail "template.render" loc ("Unknown filter " ^ name ^ ".") "Use one of the fifteen filters."

and call env sc loc name kwargs body =
  match List.assoc_opt name env.components with
  | None ->
      fail "template.bindings" loc
        (Printf.sprintf "No component named %s." name)
        (Printf.sprintf "Add _shared/%s/%s.html, or check the name." name name)
  | Some c ->
      (match (c.uses_caller, body) with
      | true, None ->
          fail "template.render" loc
            (name ^ " places a slot with caller(), so it is called with {% call %}.")
            (Printf.sprintf "Write {%% call %s(…) %%}…{%% endcall %%}." name)
      | false, Some _ ->
          fail "template.render" loc
            (name ^ " has no slot (it never uses caller()).")
            (Printf.sprintf "Write {{ %s(…) }} without a body." name)
      | _ -> ());
      let args = List.map (fun (k, x) -> (k, eval env sc x)) kwargs in
      let inner = { vars = Hashtbl.create 8; parent = None } in
      List.iter (fun (k, v) -> Hashtbl.replace inner.vars k v) args;
      Option.iter (fun b -> Hashtbl.replace inner.vars "caller" (V.Markup b)) body;
      let cenv = { env with globals = [ ("site", env.site) ] } in
      let b = Buffer.create 1024 in
      nodes cenv inner b c.template.nodes;
      Buffer.contents b

and print_value loc b = function
  | V.Str s -> Buffer.add_string b (escape_html s)
  | V.Markup s -> Buffer.add_string b s
  | V.Int i -> Buffer.add_string b (string_of_int i)
  | V.Float f -> Buffer.add_string b (V.float_text f)
  | v ->
      fail "template.value" loc
        (Printf.sprintf "Printing %s is not allowed: only strings and numbers print." (V.kind v))
        "Print a field of it, loop over it, or test it in {% if %}."

and nodes env sc b ns =
  List.iter
    (function
      | Text s -> Buffer.add_string b s
      | Print e -> print_value e.loc b (eval env sc e)
      | If { branches; else_; _ } -> (
          match List.find_opt (fun (c, _) -> V.truthy (eval env sc c)) branches with
          | Some (_, body) -> nodes env sc b body
          | None -> Option.iter (nodes env sc b) else_)
      | For { targets; iter; body; empty; loc } ->
          let items =
            match eval env sc iter with
            | V.List l -> l
            | V.Map _ ->
                fail "template.render" loc "A map is looped with | items."
                  "Write for k, v in m | items."
            | v ->
                fail "template.render" loc
                  ("for needs a list, not " ^ V.kind v ^ ".")
                  "Loop over a list from config."
          in
          let n = List.length items in
          if n = 0 then Option.iter (nodes env sc b) empty
          else
            List.iteri
              (fun i item ->
                let inner = { vars = Hashtbl.create 4; parent = Some sc } in
                (match (targets, item) with
                | [ x ], v -> Hashtbl.replace inner.vars x v
                | [ k; v ], V.List [ a; c ] ->
                    Hashtbl.replace inner.vars k a;
                    Hashtbl.replace inner.vars v c
                | _ ->
                    fail "template.render" loc "Two loop names need pairs." "Loop over m | items.");
                Hashtbl.replace inner.vars "loop"
                  (V.Map
                     [
                       ("index", V.Int (i + 1));
                       ("index0", V.Int i);
                       ("first", V.Bool (i = 0));
                       ("last", V.Bool (i = n - 1));
                       ("length", V.Int n);
                     ]);
                nodes env inner b body)
              items
      | Set { name; value; _ } -> Hashtbl.replace sc.vars name (eval env sc value)
      | Call_block { name; kwargs; body; loc } ->
          let inner = Buffer.create 256 in
          nodes env sc inner body;
          Buffer.add_string b (call env sc loc name kwargs (Some (Buffer.contents inner))))
    ns

let render env (t : template) =
  let b = Buffer.create 8192 in
  match nodes env { vars = Hashtbl.create 8; parent = None } b t.nodes with
  | () -> Ok (Buffer.contents b)
  | exception Fail (rule, l, what, fix) ->
      Error
        {
          Diagnostic.rule = Rule_id.v rule;
          severity = Severity.Error;
          location = Some { file = t.file; line = l.line; column = l.column };
          message = what;
          fix;
        }

(* ── Tests ── *)

let tpl ?(file = "page.html") s =
  match Parser.parse ~file s with Ok t -> t | Error d -> failwith d.message

let page =
  V.Map
    [
      ("title", V.Str "Tom & <Jerry>");
      ("tags", V.List [ V.Str "a"; V.Str "b" ]);
      ("price", V.Int 990);
      ("hero", V.Map [ ("src", V.Str "h.webp"); ("alt", V.Str "A hero") ]);
      ( "posts",
        V.List
          [
            V.Map [ ("t", V.Str "x"); ("draft", V.Bool true) ];
            V.Map [ ("t", V.Str "y"); ("draft", V.Bool false) ];
          ] );
    ]

let site = V.Map [ ("name", V.Str "Site") ]

let comps =
  [
    ( "card",
      {
        template = tpl ~file:"card.html" "<a>{{ title }}{{ caller() }}</a>{{ site.name }}";
        uses_caller = true;
      } );
    ("pill", { template = tpl ~file:"pill.html" "<b>{{ label | upper }}</b>"; uses_caller = false });
  ]

let env = { globals = [ ("page", page); ("site", site) ]; components = comps; site }
let r s = render env (tpl s)

let%test "prints escape; markup from components does not" =
  r "<h1>{{ page.title }}</h1>{{ pill(label=page.tags | join(\", \")) }}"
  = Ok "<h1>Tom &amp; &lt;Jerry&gt;</h1><b>A, B</b>"

let%test "call blocks pass their body; components see their inputs and site only" =
  r "{% call card(title=page.hero.alt) %}<i>{{ page.price }}</i>{% endcall %}"
  = Ok "<a>A hero<i>990</i></a>Site"

let%test "loops, loop variables, empty else, selectattr" =
  r
    "{% for p in page.posts | rejectattr(\"draft\") %}{{ loop.index }}{{ p.t }}{% endfor %}{% for \
     x in [] %}{% else %}none{% endfor %}"
  = Ok "1ynone"

let%test "a missing value is a located finding with the path" =
  match r "\n  {{ page.hero.title }}" with
  | Error { rule; location = Some { line = 2; _ }; message; _ } ->
      Rule_id.to_string rule = "template.bindings" && message = "page.hero.title is not set."
  | _ -> false

let%test "a typo gets the closest key" =
  match r "{{ page.titel }}" with
  | Error d ->
      d.fix
      = "Did you mean page.title? Otherwise add \"titel\" to the config, or guard it with is \
         defined."
  | Ok _ -> false

let%test "printing a list or a boolean is an error" =
  match (r "{{ page.tags }}", r "{{ true }}") with
  | Error a, Error b ->
      Rule_id.to_string a.rule = "template.value" && Rule_id.to_string b.rule = "template.value"
  | _ -> false

let%test "a slot component called without call is an error" =
  match r "{{ card(title=\"x\") }}" with
  | Error d -> d.fix = "Write {% call card(…) %}…{% endcall %}."
  | Ok _ -> false

let%test "is defined guards absence" =
  r
    "{% if page.missing is defined %}a{% else %}b{% endif %}{{ 'y' if page.title is not none else \
     'n' }}"
  = Ok "by"

let%test "an unknown component names the file to add" =
  match r "{{ hero(x=1) }}" with
  | Error d -> d.fix = "Add _shared/hero/hero.html, or check the name."
  | Ok _ -> false

let%test "tojson is safe inside HTML" =
  r "{{ {\"a\": \"</script>&\"} | tojson }}"
  = Ok "{&#34;a&#34;:&#34;\\u003c/script\\u003e\\u0026&#34;}"
