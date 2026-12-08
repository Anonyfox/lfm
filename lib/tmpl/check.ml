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
  | Str -> V.describe `Str
  | Int -> V.describe `Int
  | Float -> V.describe `Float
  | Bool -> V.describe `Bool
  | None_ -> V.describe `None
  | Markup -> V.describe `Markup
  | List _ -> V.describe `List
  | Map _ -> V.describe `Map
  | Unknown -> "a value"
  | Items _ -> "a list of pairs"

type component = Component.t = {
  name : string;
  file : string;
  nodes : S.node list;
  inputs : string list;
  uses_caller : bool;
}

(* Names a template has without binding them, and the names no component may take. *)
let implicit = [ "page"; "site"; "loop"; "caller" ]
let reserved = implicit @ Parser.keywords @ Parser.banned_functions

let ident n =
  n <> ""
  && (match n.[0] with 'a' .. 'z' -> true | _ -> false)
  && String.for_all (function 'a' .. 'z' | '0' .. '9' | '_' -> true | _ -> false) n

let taken n = List.mem n reserved || List.mem n Parser.filters

(* The nearest valid name: lowercase, separators as "_", other characters dropped, starting with a
   letter, clear of the names templates use. 2col becomes col; a name with no letters, component. *)
let suggest n =
  let b = Buffer.create (String.length n) in
  String.iter
    (fun c ->
      match Char.lowercase_ascii c with
      | ('a' .. 'z' | '0' .. '9' | '_') as c -> Buffer.add_char b c
      | '-' | ' ' | '.' -> Buffer.add_char b '_'
      | _ -> ())
    n;
  let s = Buffer.contents b in
  let rec from i =
    if i < String.length s && not (s.[i] >= 'a' && s.[i] <= 'z') then from (i + 1) else i
  in
  let i = from 0 in
  let s = String.sub s i (String.length s - i) in
  let s = if s = "" then "component" else s in
  if taken s then s ^ "_part" else s

let component_name n =
  if not (ident n) then
    let snake = suggest n in
    Error
      ( Printf.sprintf "_shared/%s/ is not a component name: names are lowercase identifiers." n,
        Printf.sprintf "Rename it to _shared/%s/ (and its files to %s.*)." snake snake )
  else if taken n then
    Error
      ( Printf.sprintf "_shared/%s/ clashes with the name %s that templates already use." n n,
        "Choose another name." )
  else Ok ()

(* ── Collecting findings ── *)

(* Findings of one check, each once, shared by every nested context. *)
type found = {
  list : Diagnostic.t list ref;
  seen : (Diagnostic.t, unit) Hashtbl.t;
  bodies : (string * (string * shape) list, unit) Hashtbl.t;
      (* component bodies already checked, by name and argument shapes *)
}

let new_found () = { list = ref []; seen = Hashtbl.create 8; bodies = Hashtbl.create 8 }

type ctx = {
  file : string;
  found : found;
  comps : component list;
  guards : string list; (* paths proven present by an enclosing if *)
  vars : (string * shape) list;
  via : string; (* for findings inside a component: where it was called *)
  stack : string list; (* the components being checked, innermost first *)
  unbound_fix : string option; (* the fix for a name not defined here, when the place has its own *)
}

let report c rule (loc : loc) message fix =
  let message = if c.via = "" then message else message ^ " (" ^ c.via ^ ")" in
  let d = Rule.at rule c.file ~line:loc.line ~column:loc.column message ~fix in
  if not (Hashtbl.mem c.found.seen d) then (
    Hashtbl.replace c.found.seen d ();
    c.found.list := d :: !(c.found.list))

let guarded c e =
  match Ast.path_text e with
  | Some p -> List.exists (fun g -> g = p || String.starts_with ~prefix:(g ^ ".") p) c.guards
  | None -> false

(* The paths a condition proves present when it holds, and those it proves present when it fails
   (what an else branch, or a later elif, may read). *)
let rec proven (e : expr) =
  match e.e with
  | Binop (And, a, b) -> proven a @ proven b
  | Not a -> refuted a
  | Test { arg; name = Is_defined; negated = false; _ }
  | Test { arg; name = Is_none; negated = true; _ } ->
      Option.to_list (Ast.path_text arg)
  | Var _ | Attr _ | Index _ -> Option.to_list (Ast.path_text e)
  | _ -> []

and refuted (e : expr) =
  match e.e with
  | Binop (Or, a, b) -> refuted a @ refuted b
  | Not a -> proven a
  | Test { arg; name = Is_defined; negated = true; _ } -> Option.to_list (Ast.path_text arg)
  | _ -> []

(* Bare paths in a condition's truth positions: testing them is how a template asks whether they
   exist, so reading them there needs no guard. *)
let rec tested (e : expr) =
  match e.e with
  | Var _ | Attr _ | Index _ -> Option.to_list (Ast.path_text e)
  | Not a -> tested a
  | Binop ((And | Or), a, b) -> tested a @ tested b
  | _ -> []

(* Each branch of an if with the guards it holds under: its own condition, and every earlier one
   having failed; the else branch under all of them failing. *)
let branch_guards branches =
  let rec go before = function
    | [] -> ([], before)
    | (cond, body) :: rest ->
        let mine, else_guards = go (refuted cond @ before) rest in
        ((cond, body, proven cond @ before) :: mine, else_guards)
  in
  go [] branches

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
          report c Tmpl_rules.bindings e.loc
            (Printf.sprintf "%s is not defined here." x)
            (match c.unbound_fix with
            | Some fix -> fix
            | None ->
                if x = "page" then
                  "Components see only their inputs and site: pass the value as an input, \
                   card(title=page.title)."
                else "Use page or site, a loop variable, or a name set with {% set %}.");
          Unknown)
  | Attr (a, f) -> access c e (ex a) f
  | Index (a, i) -> (
      let sa = ex a in
      match (i.e, sa) with
      | Ast.Str k, _ -> access c e sa k
      | _ -> (
          match (sa, ex i) with
          | List el, (Int | Unknown) -> el
          (* A key computed at render time: any of the map's values. *)
          | Map m, (Str | Unknown) -> (
              match m with
              | [] -> Unknown
              | (_, x) :: xs -> List.fold_left (fun acc (_, y) -> common acc y) x xs)
          | Unknown, _ -> Unknown
          | List _, si ->
              report c Tmpl_rules.render e.loc
                (Printf.sprintf "A list is indexed with integers, not %s." (kind si))
                "Index lists with numbers, maps with strings.";
              Unknown
          | Map _, si ->
              report c Tmpl_rules.render e.loc
                (Printf.sprintf "A map is indexed with strings, not %s." (kind si))
                "Index lists with numbers, maps with strings.";
              Unknown
          | _ ->
              report c Tmpl_rules.render e.loc
                (Printf.sprintf "%s cannot be indexed." (kind sa))
                "Index lists with numbers, maps with strings.";
              Unknown))
  | Slice (a, x, y) ->
      Option.iter (fun v -> ignore (ex v)) x;
      Option.iter (fun v -> ignore (ex v)) y;
      let sa = ex a in
      (match sa with
      | List _ | Str | Unknown -> ()
      | _ ->
          report c Tmpl_rules.render e.loc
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
          report c Tmpl_rules.render e.loc ("Cannot negate " ^ kind s ^ ".") "Use a number.";
          Unknown)
  | Binop ((And | Or), a, b) ->
      ignore (ex a);
      ignore (ex b);
      Bool
  | Binop (Concat, a, b) -> (
      match (ex a, ex b) with
      | (Str | Unknown), (Str | Unknown) -> Str
      | x, y ->
          report c Tmpl_rules.render e.loc
            (Printf.sprintf "~ joins strings, not %s and %s." (kind x) (kind y))
            "Keep numbers apart: {{ a }} {{ b }}, or store the text in config.";
          Str)
  | Binop (((Add | Sub | Mul | Mod) as op), a, b) -> (
      match (ex a, ex b) with
      | Int, Int -> Int
      | Unknown, (Int | Float | Unknown) | (Int | Float), Unknown -> Unknown
      | (Int | Float), (Int | Float) -> Float
      | Str, Str when op = Add ->
          report c Tmpl_rules.render e.loc "+ does not join strings." "Use ~ to join strings.";
          Str
      | x, y ->
          report c Tmpl_rules.render e.loc
            (Printf.sprintf "Arithmetic needs numbers, not %s and %s." (kind x) (kind y))
            "Use numbers from config.";
          Unknown)
  | Binop (_, a, b) ->
      ignore (ex a);
      ignore (ex b);
      Bool
  | Cond { cond; then_; else_ } ->
      let g = { c with guards = proven cond @ c.guards } in
      ignore (expr { g with guards = tested cond @ g.guards } cond);
      let t = expr g then_ in
      common t (expr { c with guards = refuted cond @ c.guards } else_)
  | Test { arg; name; args; _ } ->
      List.iter (fun x -> ignore (ex x)) args;
      if name = Is_defined then
        ignore (expr { c with guards = Option.to_list (Ast.path_text arg) @ c.guards } arg)
      else ignore (ex arg);
      Bool
  | Filter { arg; name; args; kwargs } ->
      let shapes = List.map ex args in
      List.iter (fun (_, x) -> ignore (ex x)) kwargs;
      filter c e.loc name (ex arg) kwargs args shapes
  | Call { name; kwargs } ->
      call c e.loc name kwargs ~block:false;
      Markup
  | Caller -> Markup

and access c e base f =
  (* The path of what holds the field, from the expression itself; a value with no path (a filter's
     result, a literal) is named neutrally. Computed only for a finding: a field that is there
     costs nothing. *)
  let parent () = match e.e with Attr (a, _) | Index (a, _) -> Ast.path_text a | _ -> None in
  let holder () = Option.value ~default:"the value" (parent ()) in
  let q = Lfm_base.Text.quote f in
  match base with
  | Map m -> (
      match List.assoc_opt f m with
      | Some s -> s
      | None ->
          (if not (guarded c e) then
             let keys = List.map fst m in
             let path = Ast.path_text e in
             let guard =
               match path with
               | Some p -> Printf.sprintf ", or guard it with {%% if %s is defined %%}" p
               | None -> ""
             in
             let fix =
               match (Fuzzy.closest f keys, parent ()) with
               | Some k, Some p ->
                   Printf.sprintf "Did you mean %s.%s? Otherwise add %s to the config%s." p k q
                     guard
               | Some k, None ->
                   Printf.sprintf "Did you mean the field %s? Otherwise add %s%s." k q guard
               | None, _ when keys = [] ->
                   Printf.sprintf "%s has no fields; add %s to the config%s." (holder ()) q guard
               | None, _ ->
                   Printf.sprintf "%s has %s. Add %s to the config%s." (holder ())
                     (String.concat ", " (List.filteri (fun i _ -> i < 8) keys))
                     q guard
             in
             let what =
               match path with
               | Some p -> p ^ " is not set."
               | None -> Printf.sprintf "The value has no field %s." f
             in
             report c Tmpl_rules.bindings e.loc what fix);
          Unknown)
  | Unknown -> Unknown
  | None_ ->
      (* null in the config: rendering would fail on the field, unless an if keeps it out. *)
      if not (guarded c e) then
        report c Tmpl_rules.bindings e.loc
          (Printf.sprintf "%s is null, so it has no field %s." (holder ()) f)
          (match parent () with
          | Some p ->
              Printf.sprintf "Guard it with {%% if %s %%}, or give it a value in the config." p
          | None -> "Give it a value in the config.");
      Unknown
  | s ->
      report c Tmpl_rules.render e.loc
        (Printf.sprintf "%s is %s, which has no field %s."
           (String.capitalize_ascii (holder ()))
           (kind s) f)
        "Read fields of maps only.";
      Unknown

and filter c loc name s kwargs raw_args arg_shapes =
  Option.iter
    (fun (what, fix) -> report c Tmpl_rules.render loc what fix)
    (Ast.signature_problem name ~positional:(List.length raw_args) ~keywords:(List.map fst kwargs));
  (* Positional arguments that must be strings: replace's two, join's separator, the field a
     selectattr reads. *)
  List.iteri
    (fun i sh ->
      let wants_str =
        match name with Replace | Join -> true | Selectattr | Rejectattr -> i = 0 | _ -> false
      in
      if wants_str && not (sh = Str || sh = Unknown) then
        report c Tmpl_rules.render loc
          (Printf.sprintf "%s takes a string here, not %s." (Ast.filter_name name) (kind sh))
          ("Write " ^ (Ast.signature name).usage ^ "."))
    arg_shapes;
  (* selectattr's test is written as a literal, and only eq takes a value. *)
  (match (name, raw_args) with
  | (Selectattr | Rejectattr), [ _; { e = Ast.Str t; _ } ] when t = "defined" || t = "none" -> ()
  | (Selectattr | Rejectattr), [ _; { e = Ast.Str "eq"; _ }; _ ] -> ()
  | (Selectattr | Rejectattr), _ :: _ :: _ ->
      report c Tmpl_rules.render loc
        (Printf.sprintf "%s tests with \"eq\" and a value, \"defined\" or \"none\"."
           (Ast.filter_name name))
        ("Write " ^ (Ast.signature name).usage ^ ".")
  | _ -> ());
  let need what ok =
    if not ok then
      report c Tmpl_rules.render loc
        (Printf.sprintf "%s needs %s, not %s." (Ast.filter_name name) what (kind s))
        "Check the value's type in config."
  in
  (* m | items is a list of [key, value] pairs to every list filter. *)
  let s = match s with Items el -> List (List (common Str el)) | s -> s in
  let elem = match s with List el -> el | _ -> Unknown in
  let attr () =
    match List.assoc_opt "attribute" kwargs with Some { e = Ast.Str a; _ } -> Some a | _ -> None
  in
  let check_attr a =
    match elem with
    | Map m when not (List.mem_assoc a m) ->
        report c Tmpl_rules.bindings loc
          (Printf.sprintf "Not every item has %s." a)
          "Give every item the field, or filter the list first."
    | _ -> ()
  in
  match name with
  | Lower | Upper | Trim | Replace ->
      need "a string" (s = Str || s = Unknown);
      Str
  | Length ->
      need "a list, a map or a string"
        (match s with List _ | Map _ | Str | Unknown -> true | _ -> false);
      Int
  | First | Last ->
      need "a list" (match s with List _ | Unknown -> true | _ -> false);
      elem
  | Join ->
      need "a list" (match s with List _ | Unknown -> true | _ -> false);
      (match elem with
      | Str | Int | Float | Unknown -> ()
      | k ->
          report c Tmpl_rules.render loc
            ("join cannot print " ^ kind k ^ ".")
            "Join strings and numbers only.");
      Str
  | Reverse ->
      need "a list or a string" (match s with List _ | Str | Unknown -> true | _ -> false);
      s
  | Sort ->
      need "a list" (match s with List _ | Unknown -> true | _ -> false);
      Option.iter check_attr (attr ());
      s
  | Selectattr | Rejectattr ->
      need "a list" (match s with List _ | Unknown -> true | _ -> false);
      s
  | Map_attr -> (
      need "a list" (match s with List _ | Unknown -> true | _ -> false);
      match attr () with
      | Some a ->
          check_attr a;
          List
            (match elem with
            | Map m -> Option.value ~default:Unknown (List.assoc_opt a m)
            | _ -> Unknown)
      | None -> Unknown)
  | Items -> (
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
  | Tojson -> Str

and call c loc name kwargs ~block =
  let shapes = List.map (fun (n, x) -> (n, expr c x)) kwargs in
  match List.find_opt (fun (k : component) -> k.name = name) c.comps with
  | Some _ when List.mem name c.stack ->
      (* A cycle would never finish rendering: a component may not call itself, directly or through
         another. *)
      let path = String.concat " → " (List.rev (name :: c.stack)) in
      report c Tmpl_rules.render loc
        (Printf.sprintf "%s calls itself (%s), so it would never finish." name path)
        "Break the cycle: render the repeated part with a loop over the data instead."
  | None ->
      report c Tmpl_rules.bindings loc
        (Printf.sprintf "No component named %s." name)
        (Printf.sprintf "Add _shared/%s/%s.html, or check the name." name name)
  | Some k ->
      let here = Printf.sprintf "%s:%d" (Filename.basename c.file) loc.line in
      if k.uses_caller && not block then
        report c Tmpl_rules.render loc
          (name ^ " places a slot with caller(), so it is called with {% call %}.")
          (Printf.sprintf "Write {%% call %s(…) %%}…{%% endcall %%}." name);
      if block && not k.uses_caller then
        report c Tmpl_rules.render loc
          (name ^ " has no slot (it never uses caller()).")
          (Printf.sprintf "Write {{ %s(…) }} without a body." name);
      let given = List.map fst kwargs in
      let missing = List.filter (fun i -> not (List.mem i given)) k.inputs in
      let extra = List.filter (fun g -> not (List.mem g k.inputs)) given in
      if missing <> [] then
        report c Tmpl_rules.bindings loc
          (Printf.sprintf "%s needs %s, which this call does not pass (%s reads %s)." name
             (String.concat ", " missing) (Filename.basename k.file) (String.concat ", " missing))
          ("Pass every input: "
          ^ String.concat ", " (List.map (fun i -> i ^ "=…") k.inputs)
          ^ "; an optional one is passed as none.");
      List.iter
        (fun x ->
          report c Tmpl_rules.bindings loc
            (Printf.sprintf "%s never reads %s." name x)
            (match Fuzzy.closest x k.inputs with
            | Some i -> Printf.sprintf "Did you mean %s=…?" i
            | None -> "Remove the argument; " ^ name ^ " reads " ^ String.concat ", " k.inputs ^ "."))
        extra;
      (* The component's body with this call's shapes: every path it reads must exist in what is
         passed. Once per distinct set of shapes: nested components that call each other several
         times would otherwise be checked exponentially often. *)
      let key = (name, List.sort compare shapes) in
      if missing = [] && not (Hashtbl.mem c.found.bodies key) then
        let () = Hashtbl.replace c.found.bodies key () in
        let site = Option.value ~default:Unknown (List.assoc_opt "site" c.vars) in
        ignore
        @@ nodes
             {
               c with
               file = k.file;
               vars = shapes @ [ ("site", site) ];
               guards = [];
               via = "called at " ^ here;
               stack = name :: c.stack;
             }
             k.nodes

and attrs c (al : S.attr list) =
  List.iter
    (function
      | S.Attr { value = Some parts; _ } ->
          List.iter (function S.Hole e -> scalar c e (expr c e) | S.Lit _ -> ()) parts
      | S.Attr { value = None; _ } -> ()
      | S.Attr_if { branches; else_; _ } ->
          let each, otherwise = branch_guards branches in
          List.iter
            (fun (cond, a, gs) ->
              let g = { c with guards = gs @ c.guards } in
              ignore (expr { g with guards = tested cond @ g.guards } cond);
              attrs g a)
            each;
          Option.iter (attrs { c with guards = otherwise @ c.guards }) else_)
    al

and scalar c e s =
  match s with
  | Str | Int | Float | Unknown -> ()
  | _ ->
      report c Tmpl_rules.value e.loc
        (Printf.sprintf "Printing %s is not allowed here: only strings and numbers print." (kind s))
        "Print a field of it."

(* Check nodes in order and return the scope after them. As in Jinja, elements and if branches are
   not scopes: a {% set %} there is visible after them (after an if, only a name every branch sets,
   else included). A loop's body and a call's body are scopes of their own. *)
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
              report cur Tmpl_rules.value e.loc
                (Printf.sprintf "Printing %s is not allowed: only strings and numbers print."
                   (kind s))
                "Print a field of it, loop over it, or test it in {% if %}.")
      | S.Element { attrs = a; children; _ } ->
          attrs cur a;
          c := nodes cur children
      | S.Raw_element { attrs = a; body; lang; _ } ->
          attrs cur a;
          List.iter
            (function
              | S.Hole e ->
                  let s = expr cur e in
                  if lang = Lit.Css then scalar cur e s
                  else if s = Markup then
                    report cur Tmpl_rules.value e.loc "A component's HTML cannot go into a script."
                      "Call components in HTML; pass values to the script instead."
              | S.Lit _ -> ())
            body
      | S.If { branches; else_; _ } -> (
          let each, otherwise = branch_guards branches in
          let after =
            List.map
              (fun (cond, body, gs) ->
                let g = { cur with guards = gs @ cur.guards } in
                ignore (expr { g with guards = tested cond @ g.guards } cond);
                nodes g body)
              each
            @ Option.to_list (Option.map (nodes { cur with guards = otherwise @ cur.guards }) else_)
          in
          (* The names each branch set, beyond what was in scope before. *)
          let set_in (b : ctx) =
            let rec take l =
              if l == cur.vars then [] else match l with x :: r -> x :: take r | [] -> []
            in
            take b.vars
          in
          if else_ <> None then
            match List.map set_in after with
            | first :: others ->
                let everywhere =
                  List.filter (fun (n, _) -> List.for_all (List.mem_assoc n) others) first
                in
                c := { cur with vars = everywhere @ cur.vars }
            | [] -> ())
      | S.For { targets; iter; body; empty; loc; _ } ->
          let s = expr cur iter in
          let bind =
            match (targets, s) with
            | [ x ], List el -> [ (x, el) ]
            | [ x ], Unknown -> [ (x, Unknown) ]
            | [ k; v ], Items el -> [ (k, Str); (v, el) ]
            | [ k; v ], (Unknown | List _) -> [ (k, Unknown); (v, Unknown) ]
            | _, Map _ ->
                report cur Tmpl_rules.render loc "A map is looped with | items."
                  "Write for k, v in m | items.";
                List.map (fun t -> (t, Unknown)) targets
            | [ _ ], Items _ ->
                report cur Tmpl_rules.render loc "items gives pairs; loop with two names."
                  "Write for k, v in m | items.";
                List.map (fun t -> (t, Unknown)) targets
            | _, s ->
                report cur Tmpl_rules.render loc
                  ("for needs a list, not " ^ kind s ^ ".")
                  "Loop over a list from config.";
                List.map (fun t -> (t, Unknown)) targets
          in
          let loop =
            Map
              [ ("index", Int); ("index0", Int); ("first", Bool); ("last", Bool); ("length", Int) ]
          in
          ignore (nodes { cur with vars = (("loop", loop) :: bind) @ cur.vars } body);
          Option.iter (fun e -> ignore (nodes cur e)) empty
      | S.Set { name; value; _ } -> c := { cur with vars = (name, expr cur value) :: cur.vars }
      | S.Call_block { name; kwargs; body; loc } ->
          ignore (nodes cur body);
          call cur loc name kwargs ~block:true)
    ns;
  !c

(* ── Component inputs ── *)

let infer ~name ~file ns =
  let reads = ref [] and binds = ref [] and caller = ref false and page_at = ref None in
  S.iter ns
    ~node:(function
      | S.For { targets; _ } -> binds := targets @ !binds
      | S.Set { name; _ } -> binds := name :: !binds
      | _ -> ())
    ~expr:(fun (e : expr) ->
      match e.e with
      | Var x ->
          if x = "page" && !page_at = None then page_at := Some e.loc;
          reads := x :: !reads
      | Caller -> caller := true
      | _ -> ());
  let found = ref [] in
  let err (l : loc) message fix =
    found := Rule.at Tmpl_rules.bindings file ~line:l.line ~column:l.column message ~fix :: !found
  in
  Option.iter
    (fun l ->
      err l
        (name ^ " reads page; a component sees only its inputs and site.")
        (Printf.sprintf "Pass the value as an input: %s(title=page.title), and read title." name))
    !page_at;
  let inputs =
    List.sort_uniq compare
      (List.filter (fun x -> (not (List.mem x !binds)) && not (List.mem x implicit)) !reads)
  in
  if !found <> [] then Error !found
  else Ok { name; file; nodes = ns; inputs; uses_caller = !caller }

let page ~file ~page:pv ~site ~components ns =
  let c =
    {
      file;
      found = new_found ();
      comps = components;
      guards = [];
      vars = [ ("page", shape_of pv); ("site", site) ];
      via = "";
      stack = [];
      unbound_fix = None;
    }
  in
  ignore (nodes c ns);
  List.rev !(c.found.list)

(* ── Fields read anywhere: what makes a config key used ── *)

let fields ns =
  let acc = Hashtbl.create 64 in
  let add k = Hashtbl.replace acc k () in
  S.iter ns ~expr:(fun (e : expr) ->
      match e.e with
      | Attr (_, f) -> add f
      | Index (_, { e = Ast.Str k; _ }) -> add k
      | Filter { name; args; kwargs; _ } -> (
          List.iter
            (fun (k, (x : expr)) -> match (k, x.e) with "attribute", Ast.Str a -> add a | _ -> ())
            kwargs;
          match (name, args) with
          | (Selectattr | Rejectattr), { e = Ast.Str k; _ } :: _ -> add k
          | _ -> ())
      | _ -> ());
  Hashtbl.fold (fun k () a -> k :: a) acc [] |> List.sort compare

(* ── JS and CSS files ── *)

let raw ~file ~vars ~(lang : Lit.lang) (parts : S.part list) =
  let c =
    {
      file;
      found = new_found ();
      comps = [];
      guards = [];
      vars;
      via = "";
      stack = [];
      unbound_fix =
        (if List.mem_assoc "page" vars then None
         else
           Some
             "A component's CSS and JS see only site. Pass per-call values through its HTML, such \
              as style=\"--accent: {{ accent }}\", and read var(--accent).");
    }
  in
  List.iter
    (function
      | S.Hole e ->
          let s = expr c e in
          if lang = Lit.Css then scalar c e s
      | S.Lit _ -> ())
    parts;
  List.rev !(c.found.list)

let fields_raw (parts : S.part list) =
  fields (List.filter_map (function S.Hole e -> Some (S.Print e) | S.Lit _ -> None) parts)

(* ── Tests ── *)

let%fixture st ?(file = "page.html") s =
  match Result.bind (Parser.parse ~file s) Structure.build with
  | Ok n -> n
  | Error d -> failwith d.message

let%fixture pv =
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

let%fixture site = V.Map [ ("brand", V.Str "B"); ("pages", V.List []) ]

let%fixture card () =
  match
    infer ~name:"card" ~file:"card.html"
      (st ~file:"card.html"
         "<a href=\"{{ href }}\">{{ title }}{{ caller() }}</a><img alt=\"{{ image.alt }}\" \
          src=\"{{ image.src }}\">{{ site.brand }}")
  with
  | Ok c -> c
  | Error _ -> failwith "card"

let%fixture chk s =
  page ~file:"page.html" ~page:pv ~site:(shape_of site) ~components:[ card () ] (st s)

let%fixture msgs s = List.map (fun (d : Diagnostic.t) -> d.message) (chk s)
let%fixture fixes s = List.map (fun (d : Diagnostic.t) -> d.fix) (chk s)

let%test "inputs are the free names, minus site, loop, caller and locals" =
  let card = card () in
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
  suggest "2col" = "col"
  && suggest "Site-Footer" = "site_footer"
  && suggest "123" = "component"
  && suggest "Page" = "page_part"
  && Result.is_ok (component_name (suggest "-x.y"))
  && component_name "site_footer" = Ok ()
  && Result.is_error (component_name "site-footer")
  && Result.is_error (component_name "page")
  && Result.is_error (component_name "join")

let%test "an unknown name in a page" =
  fixes "{{ title }}" = [ "Use page or site, a loop variable, or a name set with {% set %}." ]

let%test "fields read anywhere" =
  fields
    (st
       "{{ page.hero.title }}{% for p in site.pages | selectattr('draft') | sort(attribute='date') \
        %}{{ p['slug'] }}{% endfor %}")
  = [ "date"; "draft"; "hero"; "pages"; "slug"; "title" ]

let%test "a component's CSS sees only site; an input there gets the custom-property fix" =
  let parts =
    match
      Result.bind
        (Parser.parse ~file:"card.css" ".card{color:{{ accent }}}")
        (Structure.build_raw ~lang:Css)
    with
    | Ok p -> p
    | Error _ -> []
  in
  match raw ~file:"card.css" ~vars:[ ("site", Map []) ] ~lang:Css parts with
  | [ d ] ->
      d.message = "accent is not defined here." && Lfm_base.Text.contains d.fix "var(--accent)"
  | _ -> false

let%test "a component that calls itself, directly or through another, is a cycle, not a hang" =
  let comp name src =
    match Result.bind (Parser.parse ~file:(name ^ ".html") src) Structure.build with
    | Ok nodes -> (
        match infer ~name ~file:(name ^ ".html") nodes with Ok c -> c | Error _ -> failwith name)
    | Error _ -> failwith name
  in
  let a = comp "tree" "<ul>{{ leaf(x=x) }}</ul>" and b = comp "leaf" "<li>{{ tree(x=x) }}</li>" in
  match
    Result.bind (Parser.parse ~file:"p.html" "{{ tree(x=1) }}") Structure.build
    |> Result.map (page ~file:"p.html" ~page:(Map []) ~site:(Map []) ~components:[ a; b ])
  with
  | Ok [ d ] -> Lfm_base.Text.contains d.message "tree → leaf → tree"
  | _ -> false

let%test "set: elements share the scope; after an if, what every branch sets" =
  msgs "<div>{% set a = 'x' %}</div>{{ a }}" = []
  && msgs "{% if page.title %}{% set b = 'x' %}{% else %}{% set b = 'y' %}{% endif %}{{ b }}" = []
  && msgs "{% if page.title %}{% set c = 'x' %}{% endif %}{{ c }}" = [ "c is not defined here." ]
  && msgs "{% for t in page.tags %}{% set d = t %}{% endfor %}{{ d }}"
     = [ "d is not defined here." ]

let%test "filter calls are checked against the filter's signature" =
  let first s = match msgs s with m :: _ -> m | [] -> "" in
  first {|{{ page.posts | sort("t") }}|} = "sort takes no positional arguments."
  && msgs {|{{ page.title | replace("a") }}|} = [ "replace takes 2 positional arguments, not 1." ]
  && msgs {|{{ page.title | upper(1) }}|} = [ "upper takes no positional arguments." ]
  && first {|{{ page.posts | map(attribute="t", attribute="t") }}|} = "attribute is given twice."
  && msgs {|{{ page.posts | map }}|} = [ "map needs attribute=…." ]
  && first {|{{ page.posts | sort(by="t") }}|} = "sort has no argument by."
  && msgs {|{{ page.tags | sort(reverse=true) | join(", ") }}|} = []

let%test "a map indexed by a string variable reads one of its values" =
  msgs {|{% for k in page.tags %}{{ page.hero[k] }}{% endfor %}|} = []
  && msgs {|{{ page.hero[page.n] }}|} = [ "A map is indexed with strings, not an integer." ]
  && msgs {|{{ page.tags[page.title] }}|} = [ "A list is indexed with integers, not a string." ]

let%test "component names that the grammar or a refused function owns are refused" =
  List.for_all
    (fun n -> Result.is_error (component_name n))
    [ "range"; "dict"; "not"; "if"; "in"; "is"; "caller"; "upper" ]
  && Result.is_ok (component_name "card")

let%test "nested components that call each other twice are checked in linear time" =
  let depth = 16 in
  let comp i =
    let body =
      if i = depth then "<b>{{ x }}</b>"
      else Printf.sprintf "{{ c%d(x=x) }}{{ c%d(x=x) }}" (i + 1) (i + 1)
    in
    let name = Printf.sprintf "c%d" i in
    match infer ~name ~file:(name ^ ".html") (st ~file:(name ^ ".html") body) with
    | Ok c -> c
    | Error _ -> failwith name
  in
  let components = List.init (depth + 1) comp in
  page ~file:"page.html" ~page:pv ~site:(shape_of site) ~components (st "{{ c0(x=page.title) }}")
  = []

let%test "a negated condition guards the else branch; a null's field needs a guard" =
  let chk' pv s =
    List.map
      (fun (d : Diagnostic.t) -> d.message)
      (page ~file:"page.html" ~page:pv ~site:(shape_of site) ~components:[] (st s))
  in
  let none = V.Map [ ("cta", V.None_) ] and empty = V.Map [] in
  chk' empty "{% if not page.cta %}x{% else %}{{ page.cta.label }}{% endif %}" = []
  && chk' empty "{% if page.cta is not defined %}x{% else %}{{ page.cta.label }}{% endif %}" = []
  && chk' empty "{% if page.a is not defined or not page.cta %}x{% else %}{{ page.cta }}{% endif %}"
     = []
  && chk' empty "{% if page.cta %}{{ page.cta.label }}{% endif %}" = []
  && chk' none "{{ page.cta.label }}" = [ "page.cta is null, so it has no field label." ]
  && chk' none "{% if page.cta %}{{ page.cta.label }}{% endif %}" = []

let%test "a field read from a value with no path names it neutrally" =
  match msgs "{{ (page.posts | first).titel }}" with
  | [ m ] -> m = "The value has no field titel."
  | _ -> false

let%test "list filters take m | items; filter arguments have their shapes" =
  msgs "{{ page.hero | items | length }}" = []
  && msgs "{% for p in page.hero | items | sort %}{{ p[0] }}{% endfor %}" = []
  && msgs {|{{ page.title | replace(1, "b") }}|}
     = [ "replace takes a string here, not an integer." ]
  && msgs {|{{ page.tags | join(3) }}|} = [ "join takes a string here, not an integer." ]
  && msgs {|{{ page.posts | selectattr("t", "eqq", "a") | length }}|}
     = [ {|selectattr tests with "eq" and a value, "defined" or "none".|} ]
  && msgs {|{{ page.posts | selectattr("t", "defined") | length }}|} = []
  && msgs "{{ page.title - page.title }}"
     = [ "Arithmetic needs numbers, not a string and a string." ]

let%test "component HTML in a script is found before rendering" =
  msgs
    "{% set m = card(href=page.title, title=page.title, image=page.hero) %}<script>x = {{ m \
     }};</script>"
  |> List.exists (fun m -> m = "A component's HTML cannot go into a script.")

let%prop "checks whatever structures without raising [budget 400ms: 500 generated templates]" =
  let card = card () in
  Fennec_hunt_prop.forall ~count:500 Lfm_testkit.template_gen (fun s ->
      match Result.bind (Parser.parse ~file:"page.html" s) Structure.build with
      | Ok nodes ->
          ignore (page ~file:"page.html" ~page:pv ~site:(shape_of site) ~components:[ card ] nodes);
          ignore (fields nodes);
          true
      | Error _ -> true)

(* Every component name a template calls, in any branch: what makes a component used. *)
let calls nodes =
  let out = ref [] in
  let add n = if not (List.mem n !out) then out := n :: !out in
  (* S.iter visits every expression inside another already. *)
  S.iter
    ~node:(function S.Call_block { name; _ } -> add name | _ -> ())
    ~expr:(fun (e : Ast.expr) -> match e.e with Ast.Call { name; _ } -> add name | _ -> ())
    nodes;
  List.rev !out

let%test "calls names each component once, nested calls and call blocks included" =
  calls (st "{{ a(x=b(y=c(z=1))) }}{% call d(k=a(x=1)) %}{% endcall %}") = [ "a"; "b"; "c"; "d" ]
