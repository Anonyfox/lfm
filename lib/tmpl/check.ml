open Ast
module V = Value
module S = Structure
open Lfm_base

type shape =
  | Str
  | Int
  | Float
  | Bool
  | None_
  | Markup
  | Unknown
  | List of shape  (** The shape every element shares. *)
  | Map of (string * shape) list
  | Items of shape  (** [m | items]: pairs of a string and this. *)

let rec shape_of : V.t -> shape = function
  | V.Str _ -> Str
  | V.Int _ -> Int
  | V.Float _ -> Float
  | V.Bool _ -> Bool
  | V.None_ -> None_
  | V.Markup _ -> Markup
  | V.List [] -> List Unknown
  | V.List (x :: xs) -> List (List.fold_left (fun acc y -> common acc (shape_of y)) (shape_of x) xs)
  | V.Map m -> Map (List.map (fun (k, v) -> (k, shape_of v)) m)

(* What two values share: maps keep the keys both have; different kinds are unknown. *)
and common a b =
  match (a, b) with
  | Map x, Map y ->
      Map
        (List.filter_map
           (fun (k, s) -> Option.map (fun t -> (k, common s t)) (List.assoc_opt k y))
           x)
  | List x, List y -> List (common x y)
  | (Int | Float), (Int | Float) -> if a = b then a else Float
  | x, y when x = y -> x
  | _ -> Unknown

let kind = function
  | Str -> "a string"
  | Int -> "an integer"
  | Float -> "a number"
  | Bool -> "a boolean"
  | None_ -> "none"
  | Markup -> "component HTML"
  | Unknown -> "a value"
  | List _ -> "a list"
  | Map _ -> "a map"
  | Items _ -> "a list of pairs"

type component = {
  name : string;
  file : string;
  nodes : S.node list;
  inputs : string list;
  uses_caller : bool;
}

let reserved = [ "page"; "site"; "loop"; "caller"; "none"; "true"; "false" ]

let component_name n =
  let ident =
    n <> ""
    && (match n.[0] with 'a' .. 'z' -> true | _ -> false)
    && String.for_all (function 'a' .. 'z' | '0' .. '9' | '_' -> true | _ -> false) n
  in
  if not ident then
    let snake = String.map (function '-' | ' ' | '.' -> '_' | c -> Char.lowercase_ascii c) n in
    Error
      ( Printf.sprintf "_shared/%s/ is not a component name: names are lowercase identifiers." n,
        Printf.sprintf "Rename it to _shared/%s/ (and its files to %s.*)." snake snake )
  else if List.mem n reserved || List.mem n Parser.filters then
    Error
      ( Printf.sprintf "_shared/%s/ clashes with the name %s that templates already use." n n,
        "Choose another name." )
  else Ok ()

(* ── Collecting findings ── *)

type ctx = {
  file : string;
  found : Diagnostic.t list ref; (* shared by every nested context *)
  comps : component list;
  guards : string list; (* paths proven present by an enclosing if *)
  vars : (string * shape) list;
  via : string; (* for findings inside a component: where it was called *)
  reads : (string, unit) Hashtbl.t; (* every page.… and site.… path read *)
}

let report c rule (loc : loc) message fix =
  let message = if c.via = "" then message else message ^ " (" ^ c.via ^ ")" in
  let d : Diagnostic.t =
    {
      rule = Rule_id.v rule;
      severity = Severity.Error;
      location = Some { file = c.file; line = loc.line; column = loc.column };
      message;
      fix;
    }
  in
  if not (List.mem d !(c.found)) then c.found := d :: !(c.found)

let rec path_text e =
  match e.e with
  | Var x -> Some x
  | Attr (a, f) -> Option.map (fun p -> p ^ "." ^ f) (path_text a)
  | Index (a, { e = Ast.Str k; _ }) -> Option.map (fun p -> p ^ "." ^ k) (path_text a)
  | _ -> None

let guarded c e =
  match path_text e with
  | Some p ->
      List.exists
        (fun g ->
          g = p
          || (String.length p > String.length g && String.sub p 0 (String.length g + 1) = g ^ "."))
        c.guards
  | None -> false

(* Paths an if condition proves present in its then-branch. *)
let rec proven (e : expr) =
  match e.e with
  | Binop (And, a, b) -> proven a @ proven b
  | Test { arg; name = "defined"; negated = false; _ }
  | Test { arg; name = "none"; negated = true; _ } ->
      Option.to_list (path_text arg)
  | Var _ | Attr _ | Index _ -> Option.to_list (path_text e)
  | _ -> []

let rec expr c (e : expr) : shape =
  let ex = expr c in
  match e.e with
  | Ast.Str _ -> Str
  | Ast.Int _ -> Int
  | Ast.Float _ -> Float
  | Ast.Bool _ -> Bool
  | Ast.None_ -> None_
  | Ast.List l -> (
      match List.map ex l with [] -> List Unknown | x :: xs -> List (List.fold_left common x xs))
  | Ast.Map l -> Map (List.map (fun (k, x) -> (k, ex x)) l)
  | Var x -> (
      match List.assoc_opt x c.vars with
      | Some s -> s
      | None ->
          report c "template.bindings" e.loc
            (Printf.sprintf "%s is not defined here." x)
            (if x = "page" then
               "Components see only their inputs and site: pass the value as an input, \
                card(title=page.title)."
             else "Use page or site, a loop variable, or a name set with {% set %}.");
          Unknown)
  | Attr (a, f) -> access c e (ex a) f
  | Index (a, i) -> (
      let sa = ex a in
      match (i.e, sa) with
      | Ast.Str k, _ -> access c e sa k
      | _, List el ->
          ignore (ex i);
          el
      | _, Unknown ->
          ignore (ex i);
          Unknown
      | _ ->
          ignore (ex i);
          report c "template.render" e.loc
            (Printf.sprintf "%s cannot be indexed with a number." (kind sa))
            "Index lists with numbers, maps with strings.";
          Unknown)
  | Slice (a, x, y) ->
      Option.iter (fun v -> ignore (ex v)) x;
      Option.iter (fun v -> ignore (ex v)) y;
      let sa = ex a in
      (match sa with
      | List _ | Str | Unknown -> ()
      | _ ->
          report c "template.render" e.loc
            ("Cannot slice " ^ kind sa ^ ".")
            "Slice lists or strings.");
      sa
  | Not a ->
      ignore (ex a);
      Bool
  | Neg a -> (
      match ex a with
      | Int -> Int
      | Float -> Float
      | Unknown -> Unknown
      | s ->
          report c "template.render" e.loc ("Cannot negate " ^ kind s ^ ".") "Use a number.";
          Unknown)
  | Binop ((And | Or), a, b) ->
      ignore (ex a);
      ignore (ex b);
      Bool
  | Binop (Concat, a, b) -> (
      match (ex a, ex b) with
      | (Str | Unknown), (Str | Unknown) -> Str
      | x, y ->
          report c "template.render" e.loc
            (Printf.sprintf "~ joins strings, not %s and %s." (kind x) (kind y))
            "Keep numbers apart: {{ a }} {{ b }}, or store the text in config.";
          Str)
  | Binop ((Add | Sub | Mul | Mod), a, b) -> (
      match (ex a, ex b) with
      | Int, Int -> Int
      | (Int | Float | Unknown), (Int | Float | Unknown) -> Float
      | Str, Str ->
          report c "template.render" e.loc "+ does not join strings." "Use ~ to join strings.";
          Str
      | x, y ->
          report c "template.render" e.loc
            (Printf.sprintf "Arithmetic needs numbers, not %s and %s." (kind x) (kind y))
            "Use numbers from config.";
          Unknown)
  | Binop (_, a, b) ->
      ignore (ex a);
      ignore (ex b);
      Bool
  | Cond { cond; then_; else_ } ->
      let g = { c with guards = proven cond @ c.guards } in
      ignore (expr g cond);
      let t = expr g then_ in
      common t (ex else_)
  | Test { arg; name; args; _ } ->
      List.iter (fun x -> ignore (ex x)) args;
      if name = "defined" then
        ignore (expr { c with guards = Option.to_list (path_text arg) @ c.guards } arg)
      else ignore (ex arg);
      Bool
  | Filter { arg; name; args; kwargs } ->
      filter c e.loc name (ex arg) (List.map ex args) kwargs args
  | Call { name; kwargs } ->
      call c e.loc name kwargs ~block:false;
      Markup
  | Caller -> Markup

and access c e base f =
  (match path_text e with
  | Some p when String.length p > 5 && (String.sub p 0 5 = "page." || String.sub p 0 5 = "site.") ->
      Hashtbl.replace c.reads p ()
  | _ -> ());
  match base with
  | Map m -> (
      match List.assoc_opt f m with
      | Some s -> s
      | None ->
          (if not (guarded c e) then
             let p = Option.value ~default:"the value" (path_text e) in
             let parent = String.sub p 0 (max 0 (String.length p - String.length f - 1)) in
             let keys = List.map fst m in
             let fix =
               match Fuzzy.closest f keys with
               | Some k ->
                   Printf.sprintf
                     "Did you mean %s.%s? Otherwise add %S to the config, or guard it with {%% if \
                      %s is defined %%}."
                     parent k f p
               | None when keys = [] ->
                   Printf.sprintf
                     "%s has no fields; add %S to the config, or guard it with {%% if %s is \
                      defined %%}."
                     parent f p
               | None ->
                   Printf.sprintf
                     "%s has %s. Add %S to the config, or guard it with {%% if %s is defined %%}."
                     parent
                     (String.concat ", " (List.filteri (fun i _ -> i < 8) keys))
                     f p
             in
             report c "template.bindings" e.loc (p ^ " is not set.") fix);
          Unknown)
  | Unknown | None_ -> Unknown
  | s ->
      report c "template.render" e.loc
        (Printf.sprintf "%s is %s, which has no field %s."
           (Option.value ~default:"The value"
              (Option.map
                 (fun p -> String.sub p 0 (String.length p - String.length f - 1))
                 (path_text e)))
           (kind s) f)
        "Read fields of maps only.";
      Unknown

and filter c loc name s args kwargs raw_args =
  let need what ok =
    if not ok then
      report c "template.render" loc
        (Printf.sprintf "%s needs %s, not %s." name what (kind s))
        "Check the value's type in config."
  in
  let elem = match s with List el -> el | _ -> Unknown in
  let attr () =
    match (raw_args, List.assoc_opt "attribute" kwargs) with
    | { e = Ast.Str a; _ } :: _, _ | _, Some { e = Ast.Str a; _ } -> Some a
    | _ -> None
  in
  let check_attr a =
    match elem with
    | Map m when not (List.mem_assoc a m) ->
        report c "template.bindings" loc
          (Printf.sprintf "Not every item has %s." a)
          "Give every item the field, or filter the list first."
    | _ -> ()
  in
  ignore args;
  match name with
  | "lower" | "upper" | "trim" | "replace" ->
      need "a string" (s = Str || s = Unknown);
      Str
  | "length" ->
      need "a list, a map or a string"
        (match s with List _ | Map _ | Str | Unknown -> true | _ -> false);
      Int
  | "first" | "last" ->
      need "a list" (match s with List _ | Unknown -> true | _ -> false);
      elem
  | "join" ->
      need "a list" (match s with List _ | Unknown -> true | _ -> false);
      (match elem with
      | Str | Int | Float | Unknown -> ()
      | k ->
          report c "template.render" loc
            ("join cannot print " ^ kind k ^ ".")
            "Join strings and numbers only.");
      Str
  | "reverse" ->
      need "a list or a string" (match s with List _ | Str | Unknown -> true | _ -> false);
      s
  | "sort" ->
      need "a list" (match s with List _ | Unknown -> true | _ -> false);
      Option.iter check_attr (attr ());
      s
  | "selectattr" | "rejectattr" ->
      need "a list" (match s with List _ | Unknown -> true | _ -> false);
      s
  | "map" -> (
      need "a list" (match s with List _ | Unknown -> true | _ -> false);
      match attr () with
      | Some a ->
          check_attr a;
          List
            (match elem with
            | Map m -> Option.value ~default:Unknown (List.assoc_opt a m)
            | _ -> Unknown)
      | None ->
          report c "template.render" loc "map needs attribute=…." "Write map(attribute=\"name\").";
          Unknown)
  | "items" -> (
      match s with
      | Map m ->
          Items
            (match m with
            | [] -> Unknown
            | (_, x) :: xs -> List.fold_left (fun a (_, y) -> common a y) x xs)
      | Unknown -> Items Unknown
      | _ ->
          need "a map" false;
          Unknown)
  | "tojson" -> Str
  | _ -> Unknown

and call c loc name kwargs ~block =
  List.iter (fun (_, x) -> ignore (expr c x)) kwargs;
  match List.find_opt (fun (k : component) -> k.name = name) c.comps with
  | None ->
      report c "template.bindings" loc
        (Printf.sprintf "No component named %s." name)
        (Printf.sprintf "Add _shared/%s/%s.html, or check the name." name name)
  | Some k ->
      let here = Printf.sprintf "%s:%d" (Filename.basename c.file) loc.line in
      if k.uses_caller && not block then
        report c "template.render" loc
          (name ^ " places a slot with caller(), so it is called with {% call %}.")
          (Printf.sprintf "Write {%% call %s(…) %%}…{%% endcall %%}." name);
      if block && not k.uses_caller then
        report c "template.render" loc
          (name ^ " has no slot (it never uses caller()).")
          (Printf.sprintf "Write {{ %s(…) }} without a body." name);
      let given = List.map fst kwargs in
      let missing = List.filter (fun i -> not (List.mem i given)) k.inputs in
      let extra = List.filter (fun g -> not (List.mem g k.inputs)) given in
      if missing <> [] then
        report c "template.bindings" loc
          (Printf.sprintf "%s needs %s, which this call does not pass (%s reads %s)." name
             (String.concat ", " missing) (Filename.basename k.file) (String.concat ", " missing))
          ("Pass every input: "
          ^ String.concat ", " (List.map (fun i -> i ^ "=…") k.inputs)
          ^ "; an optional one is passed as none.");
      List.iter
        (fun x ->
          report c "template.bindings" loc
            (Printf.sprintf "%s never reads %s." name x)
            (match Fuzzy.closest x k.inputs with
            | Some i -> Printf.sprintf "Did you mean %s=…?" i
            | None -> "Remove the argument; " ^ name ^ " reads " ^ String.concat ", " k.inputs ^ "."))
        extra;
      (* The component's body with this call's shapes: every path it reads must exist in what is passed. *)
      if missing = [] then
        let vars =
          List.map (fun (n, x) -> (n, expr { c with found = ref [] } x)) kwargs
          @ [ ("site", List.assoc "site" c.vars) ]
        in
        nodes { c with file = k.file; vars; guards = []; via = "called at " ^ here } k.nodes

and attrs c (al : S.attr list) =
  List.iter
    (function
      | S.Attr { value = Some parts; _ } ->
          List.iter (function S.Hole e -> scalar c e (expr c e) | S.Lit _ -> ()) parts
      | S.Attr { value = None; _ } -> ()
      | S.Attr_if { branches; else_; _ } ->
          List.iter
            (fun (cond, a) ->
              let g = { c with guards = proven cond @ c.guards } in
              ignore (expr g cond);
              attrs g a)
            branches;
          Option.iter (attrs c) else_)
    al

and scalar c e s =
  match s with
  | Str | Int | Float | Unknown -> ()
  | _ ->
      report c "template.value" e.loc
        (Printf.sprintf "Printing %s is not allowed here: only strings and numbers print." (kind s))
        "Print a field of it."

and nodes c (ns : S.node list) =
  let c = ref c in
  List.iter
    (fun n ->
      let cur = !c in
      match n with
      | S.Text _ | S.Comment _ | S.Doctype _ -> ()
      | S.Print e -> (
          match expr cur e with
          | Str | Int | Float | Markup | Unknown -> ()
          | s ->
              report cur "template.value" e.loc
                (Printf.sprintf "Printing %s is not allowed: only strings and numbers print."
                   (kind s))
                "Print a field of it, loop over it, or test it in {% if %}.")
      | S.Element { attrs = a; children; _ } ->
          attrs cur a;
          nodes cur children
      | S.Raw_element { attrs = a; body; name; _ } ->
          attrs cur a;
          List.iter
            (function
              | S.Hole e ->
                  let s = expr cur e in
                  if name = "style" then scalar cur e s
              | S.Lit _ -> ())
            body
      | S.If { branches; else_; _ } ->
          List.iter
            (fun (cond, body) ->
              let g = { cur with guards = proven cond @ cur.guards } in
              ignore (expr g cond);
              nodes g body)
            branches;
          Option.iter (nodes cur) else_
      | S.For { targets; iter; body; empty; loc } ->
          let s = expr cur iter in
          let bind =
            match (targets, s) with
            | [ x ], List el -> [ (x, el) ]
            | [ x ], Unknown -> [ (x, Unknown) ]
            | [ k; v ], Items el -> [ (k, Str); (v, el) ]
            | [ k; v ], (Unknown | List _) -> [ (k, Unknown); (v, Unknown) ]
            | _, Map _ ->
                report cur "template.render" loc "A map is looped with | items."
                  "Write for k, v in m | items.";
                List.map (fun t -> (t, Unknown)) targets
            | [ _ ], Items _ ->
                report cur "template.render" loc "items gives pairs; loop with two names."
                  "Write for k, v in m | items.";
                List.map (fun t -> (t, Unknown)) targets
            | _, s ->
                report cur "template.render" loc
                  ("for needs a list, not " ^ kind s ^ ".")
                  "Loop over a list from config.";
                List.map (fun t -> (t, Unknown)) targets
          in
          let loop =
            Map
              [ ("index", Int); ("index0", Int); ("first", Bool); ("last", Bool); ("length", Int) ]
          in
          nodes { cur with vars = (("loop", loop) :: bind) @ cur.vars } body;
          Option.iter (nodes cur) empty
      | S.Set { name; value; _ } -> c := { cur with vars = (name, expr cur value) :: cur.vars }
      | S.Call_block { name; kwargs; body; loc } ->
          nodes cur body;
          call cur loc name kwargs ~block:true)
    ns

(* ── Component inputs ── *)

let infer ~name ~file ns =
  let reads = ref [] and binds = ref [] and caller = ref false and page_at = ref None in
  let rec ex (e : expr) =
    match e.e with
    | Var x ->
        if x = "page" && !page_at = None then page_at := Some e.loc;
        reads := x :: !reads
    | Caller -> caller := true
    | Attr (a, _) | Not a | Neg a -> ex a
    | Index (a, b) | Binop (_, a, b) ->
        ex a;
        ex b
    | Slice (a, x, y) ->
        ex a;
        Option.iter ex x;
        Option.iter ex y
    | Ast.List l -> List.iter ex l
    | Ast.Map l -> List.iter (fun (_, x) -> ex x) l
    | Cond { cond; then_; else_ } ->
        ex cond;
        ex then_;
        ex else_
    | Filter { arg; args; kwargs; _ } ->
        ex arg;
        List.iter ex args;
        List.iter (fun (_, x) -> ex x) kwargs
    | Test { arg; args; _ } ->
        ex arg;
        List.iter ex args
    | Call { kwargs; _ } -> List.iter (fun (_, x) -> ex x) kwargs
    | Ast.Str _ | Ast.Int _ | Ast.Float _ | Ast.Bool _ | Ast.None_ -> ()
  in
  let rec at l =
    List.iter
      (function
        | S.Attr { value = Some p; _ } -> List.iter (function S.Hole e -> ex e | _ -> ()) p
        | S.Attr { value = None; _ } -> ()
        | S.Attr_if { branches; else_; _ } ->
            List.iter
              (fun (c, a) ->
                ex c;
                at a)
              branches;
            Option.iter at else_)
      l
  in
  let rec go l =
    List.iter
      (function
        | S.Text _ | S.Comment _ | S.Doctype _ -> ()
        | S.Print e -> ex e
        | S.Element { attrs; children; _ } ->
            at attrs;
            go children
        | S.Raw_element { attrs; body; _ } ->
            at attrs;
            List.iter (function S.Hole e -> ex e | _ -> ()) body
        | S.If { branches; else_; _ } ->
            List.iter
              (fun (c, b) ->
                ex c;
                go b)
              branches;
            Option.iter go else_
        | S.For { targets; iter; body; empty; _ } ->
            ex iter;
            binds := targets @ !binds;
            go body;
            Option.iter go empty
        | S.Set { name; value; _ } ->
            ex value;
            binds := name :: !binds
        | S.Call_block { kwargs; body; _ } ->
            List.iter (fun (_, x) -> ex x) kwargs;
            go body)
      l
  in
  go ns;
  let found = ref [] in
  let err (l : loc) message fix =
    found :=
      ({
         rule = Rule_id.v "template.bindings";
         severity = Severity.Error;
         location = Some { file; line = l.line; column = l.column };
         message;
         fix;
       }
        : Diagnostic.t)
      :: !found
  in
  Option.iter
    (fun l ->
      err l
        (name ^ " reads page; a component sees only its inputs and site.")
        (Printf.sprintf "Pass the value as an input: %s(title=page.title), and read title." name))
    !page_at;
  let inputs =
    List.sort_uniq compare
      (List.filter
         (fun x ->
           (not (List.mem x !binds)) && not (List.mem x [ "site"; "loop"; "caller"; "page" ]))
         !reads)
  in
  if !found <> [] then Error !found
  else Ok { name; file; nodes = ns; inputs; uses_caller = !caller }

let page ~file ~page:pv ~site ~components ns =
  let c =
    {
      file;
      found = ref [];
      comps = components;
      guards = [];
      vars = [ ("page", shape_of pv); ("site", site) ];
      via = "";
      reads = Hashtbl.create 32;
    }
  in
  nodes c ns;
  List.rev !(c.found)

(* ── Tests ── *)

let st ?(file = "page.html") s =
  match Result.bind (Parser.parse ~file s) Structure.build with
  | Ok n -> n
  | Error d -> failwith d.message

let pv =
  V.Map
    [
      ("title", V.Str "T");
      ("hero", V.Map [ ("headline", V.Str "H"); ("image", V.Str "i.webp") ]);
      ( "posts",
        V.List [ V.Map [ ("t", V.Str "a"); ("draft", V.Bool true) ]; V.Map [ ("t", V.Str "b") ] ] );
      ("tags", V.List [ V.Str "x" ]);
      ("flag", V.Bool true);
      ("n", V.Int 2);
    ]

let site = V.Map [ ("brand", V.Str "B"); ("pages", V.List []) ]

let card =
  match
    infer ~name:"card" ~file:"card.html"
      (st ~file:"card.html"
         "<a href=\"{{ href }}\">{{ title }}{{ caller() }}</a><img alt=\"{{ image.alt }}\" \
          src=\"{{ image.src }}\">{{ site.brand }}")
  with
  | Ok c -> c
  | Error _ -> failwith "card"

let chk s = page ~file:"page.html" ~page:pv ~site:(shape_of site) ~components:[ card ] (st s)
let msgs s = List.map (fun (d : Diagnostic.t) -> d.message) (chk s)
let fixes s = List.map (fun (d : Diagnostic.t) -> d.fix) (chk s)

let%test "inputs are the free names, minus site, loop, caller and locals" =
  card.inputs = [ "href"; "image"; "title" ] && card.uses_caller

let%test "every branch is checked, taken or not, and all problems are reported" =
  msgs
    "{% if page.flag %}{{ page.title }}{% else %}{{ page.titel }}{% endif %}{{ page.hero.title }}"
  = [ "page.titel is not set."; "page.hero.title is not set." ]

let%test "the fix names the closest key, or the keys that exist" =
  fixes "{{ page.hero.title }}"
  = [
      "page.hero has headline, image. Add \"title\" to the config, or guard it with {% if \
       page.hero.title is defined %}.";
    ]

let%test "if and is defined guard absence; nothing else does" =
  chk
    "{% if page.cta %}{{ page.cta.label }}{% endif %}{% if page.x is defined and page.y %}{{ \
     page.x.z }}{{ page.y }}{% endif %}{{ 'a' if page.q else 'b' }}"
  = []
  && msgs "{% if page.flag %}{{ page.cta }}{% endif %}" = [ "page.cta is not set." ]

let%test "a loop's element shape is what all elements share" =
  msgs "{% for p in page.posts %}{{ p.t }}{{ p.draft }}{% endfor %}" = [ "p.draft is not set." ]

let%test "printing, filters and loops are typed before rendering" =
  msgs
    "{{ page.tags }}{{ page.flag }}{{ page.title | join(',') }}{% for x in page.hero %}{% endfor \
     %}{{ page.n ~ 'x' }}"
  = [
      "Printing a list is not allowed: only strings and numbers print.";
      "Printing a boolean is not allowed: only strings and numbers print.";
      "join needs a list, not a string.";
      "A map is looped with | items.";
      "~ joins strings, not an integer and a string.";
    ]

let%test "component calls are checked both ways and the body against the passed shapes" =
  msgs "{% call card(title=page.title, href='/', image=page.hero) %}x{% endcall %}"
  = [
      "image.alt is not set. (called at page.html:1)";
      "image.src is not set. (called at page.html:1)";
    ]
  && msgs "{% call card(title=page.title, hreff='/') %}x{% endcall %}"
     = [
         "card needs href, image, which this call does not pass (card.html reads href, image).";
         "card never reads hreff.";
       ]
  && fixes "{{ card(title='a', href='/', image={\"alt\": 'a', \"src\": 's'}) }}"
     = [ "Write {% call card(…) %}…{% endcall %}." ]

let%test "a component reading page is an error with the input fix" =
  match infer ~name:"hero" ~file:"hero.html" (st ~file:"hero.html" "<h1>{{ page.title }}</h1>") with
  | Error [ d ] -> d.fix = "Pass the value as an input: hero(title=page.title), and read title."
  | _ -> false

let%test "component names" =
  component_name "site_footer" = Ok ()
  && Result.is_error (component_name "site-footer")
  && Result.is_error (component_name "page")
  && Result.is_error (component_name "join")

let%test "an unknown name in a page" =
  fixes "{{ title }}" = [ "Use page or site, a loop variable, or a name set with {% set %}." ]

(* ── Fields read anywhere: what makes a config key used ── *)

let fields ns =
  let acc = Hashtbl.create 64 in
  let add k = Hashtbl.replace acc k () in
  let rec ex (e : expr) =
    match e.e with
    | Attr (a, f) ->
        add f;
        ex a
    | Index (a, b) ->
        (match b.e with Ast.Str k -> add k | _ -> ());
        ex a;
        ex b
    | Not a | Neg a -> ex a
    | Binop (_, a, b) ->
        ex a;
        ex b
    | Slice (a, x, y) ->
        ex a;
        Option.iter ex x;
        Option.iter ex y
    | Ast.List l -> List.iter ex l
    | Ast.Map l -> List.iter (fun (_, x) -> ex x) l
    | Cond { cond; then_; else_ } ->
        ex cond;
        ex then_;
        ex else_
    | Filter { arg; args; kwargs; name } ->
        ex arg;
        (match (name, args) with
        | ("selectattr" | "rejectattr"), { e = Ast.Str k; _ } :: _ -> add k
        | _ -> ());
        List.iter
          (fun (k, x) ->
            (match (k, x.e) with "attribute", Ast.Str a -> add a | _ -> ());
            ex x)
          kwargs;
        List.iter ex args
    | Test { arg; args; _ } ->
        ex arg;
        List.iter ex args
    | Call { kwargs; _ } -> List.iter (fun (_, x) -> ex x) kwargs
    | Var _ | Caller | Ast.Str _ | Ast.Int _ | Ast.Float _ | Ast.Bool _ | Ast.None_ -> ()
  in
  let rec at l =
    List.iter
      (function
        | S.Attr { value = Some p; _ } -> List.iter (function S.Hole e -> ex e | _ -> ()) p
        | S.Attr { value = None; _ } -> ()
        | S.Attr_if { branches; else_; _ } ->
            List.iter
              (fun (c, a) ->
                ex c;
                at a)
              branches;
            Option.iter at else_)
      l
  in
  let rec go l =
    List.iter
      (function
        | S.Text _ | S.Comment _ | S.Doctype _ -> ()
        | S.Print e -> ex e
        | S.Element { attrs; children; _ } ->
            at attrs;
            go children
        | S.Raw_element { attrs; body; _ } ->
            at attrs;
            List.iter (function S.Hole e -> ex e | _ -> ()) body
        | S.If { branches; else_; _ } ->
            List.iter
              (fun (c, b) ->
                ex c;
                go b)
              branches;
            Option.iter go else_
        | S.For { iter; body; empty; _ } ->
            ex iter;
            go body;
            Option.iter go empty
        | S.Set { value; _ } -> ex value
        | S.Call_block { kwargs; body; _ } ->
            List.iter (fun (_, x) -> ex x) kwargs;
            go body)
      l
  in
  go ns;
  Hashtbl.fold (fun k () a -> k :: a) acc [] |> List.sort compare

let%test "fields read anywhere" =
  fields
    (st
       "{{ page.hero.title }}{% for p in site.pages | selectattr('draft') | sort(attribute='date') \
        %}{{ p['slug'] }}{% endfor %}")
  = [ "date"; "draft"; "hero"; "pages"; "slug"; "title" ]

(* ── JS and CSS files ── *)

let raw ~file ~vars ~components ~css (parts : S.part list) =
  let c =
    {
      file;
      found = ref [];
      comps = components;
      guards = [];
      vars;
      via = "";
      reads = Hashtbl.create 4;
    }
  in
  List.iter
    (function
      | S.Hole e ->
          let s = expr c e in
          if css then scalar c e s
      | S.Lit _ -> ())
    parts;
  let component = not (List.mem_assoc "page" vars) in
  List.rev_map
    (fun (d : Diagnostic.t) ->
      if component && String.ends_with ~suffix:"is not defined here." d.message then
        {
          d with
          fix =
            "A component's CSS and JS see only site. Pass per-call values through its HTML, such \
             as style=\"--accent: {{ accent }}\", and read var(--accent).";
        }
      else d)
    !(c.found)

let%test "a component's CSS sees only site; an input there gets the custom-property fix" =
  let parts =
    match
      Result.bind
        (Parser.parse ~file:"card.css" ".card{color:{{ accent }}}")
        (Structure.build_raw ~js:false)
    with
    | Ok p -> p
    | Error _ -> []
  in
  match raw ~file:"card.css" ~vars:[ ("site", Map []) ] ~components:[] ~css:true parts with
  | [ d ] -> d.message = "accent is not defined here."
  | _ -> false

let fields_raw (parts : S.part list) =
  fields (List.filter_map (function S.Hole e -> Some (S.Print e) | S.Lit _ -> None) parts)
