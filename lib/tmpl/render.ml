open Ast
module V = Value
open Lfm_base
open Render_error

type env = {
  globals : (string * V.t) list;
  components : Component.t list;
  site : V.t;
  record : string -> unit;
  warn : Diagnostic.t -> unit;
  origin : string;  (** The component being rendered, [""] in the page. *)
  file : string;
  depth : int;  (** How many components deep this render is. *)
  functions : Func.t list;
  limit : int -> (string * string) option;
}

let make_env ?(components = []) ?(functions = []) ?(limit = fun _ -> None) ?(record = ignore)
    ?(warn = ignore) ~globals ~site () =
  { globals; components; site; record; warn; origin = ""; file = ""; depth = 0; functions; limit }

(* A value that prints nothing, or a loop over nothing without an else: the page shows a gap. *)
let empty_warning env (loc : loc) what fix =
  env.warn (Rule.at Tmpl_rules.empty env.file ~line:loc.line ~column:loc.column what ~fix)

(* Components nest; a cycle is refused by the checker, and this depth is the renderer's own backstop. *)
let max_depth = 64

(* The caller's limit, asked with the bytes a node adds (0 for a loop round). *)
let within env loc bytes =
  match env.limit bytes with None -> () | Some (what, fix) -> fail Tmpl_rules.render loc what fix

(* Python's indexing: a negative index counts from the end; out of range either way is [None]. *)
let nth l n =
  let n = if n < 0 then List.length l + n else n in
  if n < 0 then None else List.nth_opt l n

(* The dotted text of an access path, for messages: page.hero.src *)
let path_text e = Option.value ~default:"the value" (Ast.path_text e)

type scope = { vars : V.t Strings.Tbl.t; parent : scope option; html : bool }

let rec lookup sc x =
  match Strings.Tbl.find_opt sc.vars x with
  | Some v -> Some v
  | None -> Option.bind sc.parent (fun p -> lookup p x)

(* The arithmetic operators, apart from the other binops, so every match on them is total. *)
type arith = Plus | Minus | Times | Modulo

(* Python's modulo takes the sign of the divisor: -7 % 3 is 2, as in Jinja. Corrected only when the
   signs differ, so no sum can overflow (y = min_int included). *)
let floor_mod x y =
  let r = x mod y in
  if r <> 0 && r < 0 <> (y < 0) then r + y else r

let floor_rem x y =
  let r = Float.rem x y in
  if r <> 0. && r < 0. <> (y < 0.) then r +. y else r

(* Integers do not wrap around silently: a result past the native range is a finding. *)
let overflow loc =
  fail Tmpl_rules.render loc "The integer is too large to compute with."
    "Use smaller numbers, or store the result in config."

let checked_add loc x y =
  let r = x + y in
  if x >= 0 = (y >= 0) && r >= 0 <> (x >= 0) then overflow loc else r

let checked_mul loc x y =
  if x = 0 || y = 0 then 0
  else
    let r = x * y in
    if r / y <> x || (x = -1 && y = min_int) || (y = -1 && x = min_int) then overflow loc else r

(* Jinja uses floor modulo, MiniJinja uses Euclidean integer remainder
   and truncating float remainder. Only accept their common results. *)
let ambiguous_mod loc =
  fail Tmpl_rules.render loc "These signs give different remainders in Jinja engines."
    "Use positive operands or put the computed remainder in config."

let num_op loc op a b =
  match (a, b) with
  | (V.Int _ | V.Float _), (V.Int 0 | V.Float 0.) when op = Modulo ->
      fail Tmpl_rules.render loc "Modulo by zero." "Check the divisor."
  | V.Int x, V.Int y -> (
      match op with
      | Plus -> V.Int (checked_add loc x y)
      | Minus -> if y = min_int then overflow loc else V.Int (checked_add loc x (-y))
      | Times -> V.Int (checked_mul loc x y)
      | Modulo ->
          let r = floor_mod x y in
          if r < 0 then ambiguous_mod loc else V.Int r)
  | (V.Int _ | V.Float _), (V.Int _ | V.Float _) ->
      let f = function V.Int i -> float_of_int i | V.Float f -> f | _ -> 0. in
      let x = f a and y = f b in
      V.Float
        (match op with
        | Plus -> x +. y
        | Minus -> x -. y
        | Times -> x *. y
        | Modulo ->
            let r = floor_rem x y in
            if r <> Float.rem x y then ambiguous_mod loc else r)
  | V.Str _, V.Str _ when op = Plus -> refuse loc Plus_strings
  | _ -> refuse loc (Arithmetic (V.kind a, V.kind b))

let compare_values loc a b =
  match (a, b) with
  (* Integers exactly: past 2^53 a float cannot tell neighbours apart. *)
  | V.Int x, V.Int y -> compare x y
  | (V.Int _ | V.Float _), (V.Int _ | V.Float _) ->
      let f = function V.Int i -> float_of_int i | V.Float f -> f | _ -> 0. in
      compare (f a) (f b)
  | V.Str x, V.Str y -> compare x y
  | _ ->
      fail Tmpl_rules.render loc
        (Printf.sprintf "Cannot order %s and %s." (V.kind a) (V.kind b))
        "Compare numbers with numbers, strings with strings."

let rec equal a b =
  match (a, b) with
  | V.Bool b, ((V.Int _ | V.Float _) as n) | ((V.Int _ | V.Float _) as n), V.Bool b ->
      equal (V.Int (Bool.to_int b)) n
  | V.Int x, V.Float y | V.Float y, V.Int x -> float_of_int x = y
  | V.List x, V.List y -> List.length x = List.length y && List.for_all2 equal x y
  | V.Map x, V.Map y ->
      List.length x = List.length y
      && List.for_all
           (fun (k, v) -> match Strings.assoc_opt k y with Some w -> equal v w | None -> false)
           x
  | _ -> a = b

(* The field [f] that [e] reads from [base], the value of [a]. *)
let field (e : expr) a base f =
  match base with
  | V.Map m -> (
      match Strings.assoc_opt f m with
      | Some v -> v
      | None ->
          refuse e.loc
            (Not_set
               {
                 path = Ast.path_text e;
                 parent = Ast.path_text a;
                 field = f;
                 keys = List.map fst m;
               }))
  | V.None_ -> refuse e.loc (Null_field { parent = Ast.path_text a; field = f })
  | v -> refuse e.loc (Not_a_map { parent = Ast.path_text a; kind = V.kind v; field = f })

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
          match Strings.assoc_opt x env.globals with
          | Some v -> v
          | None -> refuse e.loc (Unbound { name = x; asset = false })))
  | Attr (a, f) -> field e a (ev a) f
  | Index (a, i) -> (
      match (ev a, ev i) with
      | V.List l, V.Int n -> (
          match nth l n with
          | Some v -> v
          | None ->
              fail Tmpl_rules.bindings e.loc
                (Printf.sprintf "%s is out of range." (path_text e))
                "Check the list's length first.")
      | (V.Map _ as m), V.Str k -> field e a m k
      | V.List _, k -> refuse e.loc (Index_list (V.kind k))
      | V.Map _, k -> refuse e.loc (Index_map (V.kind k))
      | b, _ -> refuse e.loc (Not_indexable (V.kind b)))
  | Slice (a, lo, hi) -> (
      let idx d = function
        | None -> d
        | Some x -> (
            match ev x with
            | V.Int i -> i
            | v ->
                fail Tmpl_rules.render e.loc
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
          (* By code point: a slice never cuts a letter in half. *)
          let n = Utf8.length s in
          let a, b = sub n (idx 0 lo) (idx n hi) in
          V.Str (Utf8.sub s a b)
      | v -> refuse e.loc (Cannot_slice (V.kind v)))
  | Not a -> V.Bool (not (V.truthy (ev a)))
  | Neg a -> (
      match ev a with
      | V.Int i -> if i = min_int then overflow e.loc else V.Int (-i)
      | V.Float f -> V.Float (-.f)
      | v -> refuse e.loc (Cannot_negate (V.kind v)))
  | Binop (And, a, b) -> V.Bool (V.truthy (ev a) && V.truthy (ev b))
  | Binop (Or, a, b) -> V.Bool (V.truthy (ev a) || V.truthy (ev b))
  | Binop (Concat, a, b) -> (
      match (ev a, ev b) with
      (* As Jinja: numbers join as they print. *)
      | ((V.Str _ | V.Int _ | V.Float _) as x), ((V.Str _ | V.Int _ | V.Float _) as y) ->
          let text = function
            | V.Str s -> s
            | V.Int i -> string_of_int i
            | V.Float f -> V.float_text f
            | _ -> assert false
          in
          V.Str (text x ^ text y)
      | x, y -> refuse e.loc (Concat_types (V.kind x, V.kind y)))
  | Binop (Add, a, b) -> num_op e.loc Plus (ev a) (ev b)
  | Binop (Sub, a, b) -> num_op e.loc Minus (ev a) (ev b)
  | Binop (Mul, a, b) -> num_op e.loc Times (ev a) (ev b)
  | Binop (Mod, a, b) -> num_op e.loc Modulo (ev a) (ev b)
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
        | V.Map m -> ( match x with V.Str k -> Strings.mem_assoc k m | _ -> false)
        | V.Str s -> (
            match x with
            | V.Str sub -> Lfm_base.Text.contains s sub
            | _ ->
                fail Tmpl_rules.render e.loc "Testing membership in a string needs text."
                  "Use a string on the left of in.")
        | v ->
            fail Tmpl_rules.render e.loc
              ("in needs a list, map or string, not " ^ V.kind v ^ ".")
              "Check the right-hand side."
      in
      V.Bool (if op = In then r else not r)
  | Cond { cond; then_; else_ } -> if V.truthy (ev cond) then ev then_ else ev else_
  | Test { arg; test; negated } ->
      let r =
        match test with
        | Is_defined -> present env sc arg <> None
        | Is_none -> ev arg = V.None_
        | Is_eq v -> equal (ev arg) (ev v)
      in
      V.Bool (if negated then not r else r)
  | Filter { arg; filter = f } -> filter env sc e.loc f (ev arg)
  | Call { name; kwargs } -> V.Markup (call env sc e.loc name kwargs None)
  | Fn { name; args; kwargs } -> (
      match List.find_opt (fun (f : Func.t) -> f.name = name) env.functions with
      | None ->
          fail Tmpl_rules.render e.loc
            (name ^ "() is not available here.")
            "Functions are for printables (printable.html)."
      | Some f -> (
          match Func.bind f args kwargs with
          | Error (what, fix) -> fail Tmpl_rules.bindings e.loc what fix
          | Ok bound -> (
              match
                f.run (List.map (function Func.Given a -> ev a | Func.Default d -> d) bound)
              with
              | Ok v -> v
              | Error (what, fix) -> fail Tmpl_rules.render e.loc what fix)))
  | Caller -> (
      match lookup sc "caller" with
      | Some v -> v
      | None ->
          fail Tmpl_rules.render e.loc "caller() outside a component called with {% call %}."
            "Call the component with {% call %}…{% endcall %}.")

and filter env sc loc f v =
  let name = Ast.filter_name f in
  let bad what = refuse loc (Filter_needs { filter = name; what; kind = V.kind v }) in
  let attr_key x k = match x with V.Map m -> Strings.assoc_opt k m | _ -> None in
  let string_arg x =
    match eval env sc x with
    | V.Str s -> s
    | a -> refuse loc (Filter_string { filter = name; kind = V.kind a })
  in
  let field_of a x = match attr_key x a with Some y -> y | None -> refuse loc (Item_without a) in
  match (f, v) with
  | Lower, V.Str s -> V.Str (Text_case.lowercase s)
  | Upper, V.Str s -> V.Str (Text_case.uppercase s)
  | Trim, V.Str s -> V.Str (Utf8.trim s)
  | Replace (o, n), V.Str s ->
      let o = string_arg o and n = string_arg n in
      if o = "" then (
        (* As Python: the replacement around and between every character. *)
        let b = Buffer.create (String.length s * (String.length n + 1)) in
        Buffer.add_string b n;
        let len = String.length s in
        let rec go i =
          if i < len then (
            let l = Uchar.utf_decode_length (String.get_utf_8_uchar s i) in
            Buffer.add_substring b s i l;
            Buffer.add_string b n;
            go (i + l))
        in
        go 0;
        V.Str (Buffer.contents b))
      else V.Str (Lfm_base.Text.replace_all s ~sub:o ~by:n)
  | (Lower | Upper | Trim | Replace _), _ -> bad "a string"
  | Length, V.List l -> V.Int (List.length l)
  | Length, V.Map m -> V.Int (List.length m)
  | Length, V.Str s -> V.Int (Utf8.length s)
  | First, V.List (x :: _) -> x
  | Last, V.List (x :: rest) -> List.fold_left (fun _ y -> y) x rest
  | (First | Last), V.List [] ->
      fail Tmpl_rules.render loc (name ^ " of an empty list.") "Check {% if xs %} first."
  | Join sep, V.List l ->
      let sep = Option.fold ~none:"" ~some:string_arg sep in
      V.Str
        (String.concat sep
           (List.map
              (function
                | V.Str s -> s
                | V.Int i -> string_of_int i
                | V.Float f -> V.float_text f
                | x -> refuse loc (Join_unprintable (V.kind x)))
              l))
  | Reverse, V.List l -> V.List (List.rev l)
  | Reverse, V.Str s -> V.Str (Utf8.reverse s)
  | Sort { attribute; reverse; case_sensitive }, V.List l ->
      (* Jinja's defaults: ascending, strings compared without case. *)
      let flag = Option.fold ~none:false ~some:(fun x -> V.truthy (eval env sc x)) in
      let reverse = flag reverse and case_sensitive = flag case_sensitive in
      let attribute = Option.map string_arg attribute in
      let keyed =
        List.map (fun x -> ((match attribute with Some a -> field_of a x | None -> x), x)) l
      in
      let sort lower =
        let key = function V.Str s when not case_sensitive -> V.Str (lower s) | y -> y in
        let cmp (a, _) (b, _) =
          if reverse then compare_values loc b a else compare_values loc a b
        in
        List.map (fun (k, v) -> (key k, v)) keyed |> List.stable_sort cmp |> List.map snd
      in
      let result = sort Text_case.lowercase in
      (* MiniJinja folds ASCII for sorting. Keep Unicode ordering only
         when both stable sorts agree, including ties. *)
      if
        (not case_sensitive)
        && List.exists
             (function V.Str s, _ -> String.exists (fun c -> Char.code c >= 128) s | _ -> false)
             keyed
        && result <> sort String.lowercase_ascii
      then
        fail Tmpl_rules.render loc
          "Case-insensitive sorting gives different orders across Jinja engines."
          "Use sort(case_sensitive=true) or sort the list in config.";
      V.List result
  | Select { reject; field; test }, V.List l ->
      let a = string_arg field in
      let holds =
        match test with
        | Truthy -> ( function Some f -> V.truthy f | None -> false)
        | Defined -> Option.is_some
        | Null -> ( function Some V.None_ -> true | _ -> false)
        | Equals w -> (
            let w = eval env sc w in
            function Some f -> equal f w | None -> false)
      in
      V.List (List.filter (fun x -> holds (attr_key x a) <> reject) l)
  | Map_attr a, V.List l ->
      let a = string_arg a in
      V.List (List.map (field_of a) l)
  | Items, V.Map m -> V.List (List.map (fun (k, x) -> V.List [ V.Str k; x ]) m)
  | Batch n, V.List l -> (
      match eval env sc n with
      | V.Int n when n >= 1 ->
          let rec go acc cur k = function
            | [] -> List.rev (if cur = [] then acc else V.List (List.rev cur) :: acc)
            | x :: rest ->
                if k = n then go (V.List (List.rev cur) :: acc) [ x ] 1 rest
                else go acc (x :: cur) (k + 1) rest
          in
          V.List (go [] [] 0 l)
      | x ->
          fail Tmpl_rules.render loc
            (Printf.sprintf "batch's size is %s; it takes a whole number of 1 or more."
               (match x with V.Int i -> string_of_int i | x -> V.kind x))
            "Write batch(3).")
  | Tojson, _ -> (
      match V.to_json v with
      | Some j -> V.Str (Render_escape.inert_json ~embedded:false (Json.typed ~float:V.json_text j))
      | None ->
          fail Tmpl_rules.render loc "A component's HTML cannot become JSON."
            "Pass values, not component output.")
  | (Length | First | Last | Join _ | Sort _ | Select _ | Map_attr _ | Batch _), _ -> bad "a list"
  | Reverse, _ -> bad "a list or a string"
  | Items, _ -> bad "a map"

and call env sc loc name kwargs body =
  match List.find_opt (fun (c : Component.t) -> c.name = name) env.components with
  | None -> refuse loc (No_component name)
  | Some c -> (
      env.record name;
      (match (c.uses_caller, body) with
      | true, None -> refuse loc (Needs_call_block name)
      | false, Some _ -> refuse loc (No_slot name)
      | _ -> ());
      let args = List.map (fun (k, x) -> (k, eval env sc x)) kwargs in
      let inner = { vars = Strings.Tbl.create 8; parent = None; html = sc.html } in
      List.iter (fun (k, v) -> Strings.Tbl.replace inner.vars k v) args;
      (* A slot's content was written at the call: its paths resolve from the caller's file. *)
      Option.iter
        (fun b -> Strings.Tbl.replace inner.vars "caller" (V.Markup [ Html.origin env.origin b ]))
        body;
      if env.depth >= max_depth then
        fail Tmpl_rules.render loc
          (Printf.sprintf "Components nest more than %d deep here." max_depth)
          "A component may not call itself, directly or through another.";
      let cenv =
        {
          env with
          globals = [ ("site", env.site) ];
          origin = name;
          file = c.file;
          depth = env.depth + 1;
        }
      in
      match nodes cenv inner c.nodes with
      | html -> [ Html.origin name html ]
      | exception Fail ({ file = None; _ } as f) -> raise (Fail { f with file = Some c.file }))

(* The value at a path when it is there: [is defined] asks this, without catching a failure that may
   come from somewhere else in the expression. *)
and present env sc (e : expr) =
  match e.e with
  | Var x -> ( match lookup sc x with Some v -> Some v | None -> Strings.assoc_opt x env.globals)
  (* A field of something that is not a map is simply not there: is defined answers false. *)
  | Attr (a, f) ->
      Option.bind (present env sc a) (function V.Map m -> Strings.assoc_opt f m | _ -> None)
  | Index (a, i) ->
      Option.bind (present env sc a) (fun b ->
          match (b, eval env sc i) with
          | V.List l, V.Int n -> nth l n
          | V.Map m, V.Str k -> Strings.assoc_opt k m
          | _ -> None)
  | _ -> Some (eval env sc e)

(* Context hardening happens at output. Filters consuming tojson must
   see the language string, before lfm escapes extra script delimiters. *)
and printed env sc (e : expr) =
  match eval env sc e with
  | V.Str s when sc.html && match e.e with Filter { filter = Tojson; _ } -> true | _ -> false ->
      V.Str (Render_escape.inert_json s)
  | v -> v

and attrs env sc (al : Structure.attr list) =
  List.concat_map
    (function
      | Structure.Attr { name; out = Bare; _ } -> [ (name, None) ]
      | Structure.Attr { name; out = Fixed s; _ } -> [ (name, Some s) ]
      | Structure.Attr { name; out = Spliced { pieces; url; style }; loc; _ } ->
          (* Each printed value, unescaped; [""] where the author's text is. *)
          let values =
            List.map
              (function
                | Structure.Written _ -> ""
                | Structure.Printed e ->
                    let v =
                      Render_escape.scalar e.loc
                        ~where:("the " ^ name ^ " attribute")
                        (printed env sc e)
                    in
                    if style then Render_escape.css_check e.loc v else v)
              pieces
          in
          let join f = String.concat "" (List.map2 f pieces values) in
          if url then
            Render_escape.url_check loc name
              (join (fun p v ->
                   match p with
                   | Structure.Written { raw; _ } -> raw
                   | Structure.Printed _ ->
                       String.map (fun c -> if c = '&' then Render_escape.value_amp else c) v));
          [
            ( name,
              Some
                (join (fun p v ->
                     match p with
                     | Structure.Written { quoted; _ } -> quoted
                     | Structure.Printed _ -> Html.escape_text v)) );
          ]
      | Structure.Attr_if { branches; else_; _ } -> (
          match List.find_opt (fun (c, _) -> V.truthy (eval env sc c)) branches with
          | Some (_, a) -> attrs env sc a
          | None -> Option.fold ~none:[] ~some:(attrs env sc) else_))
    al

(* Render into an accumulator, newest first: nested blocks (if, for) render straight into it, so no
   level reverses a list of its own. *)
and nodes env sc (ns : Structure.node list) : Html.node list = List.rev (nodes_into env sc [] ns)

and nodes_into env sc acc (ns : Structure.node list) : Html.node list =
  let out = ref acc in
  List.iter
    (function
      (* The template's own text is HTML as the author wrote it. *)
      | Structure.Text (s, loc) ->
          within env loc (String.length s);
          out := Html.source_text s :: !out
      | Structure.Comment s -> out := Html.comment s :: !out
      | Structure.Doctype s -> out := Html.doctype s :: !out
      | Structure.Verbatim { bytes; children; loc } ->
          within env loc (String.length bytes);
          out := Html.verbatim bytes (nodes env sc children) :: !out
      | Structure.Print e ->
          let v = printed env sc e in
          within env e.loc (match v with V.Str s -> String.length s | _ -> 16);
          (match v with
          | V.Str s when String.trim s = "" ->
              empty_warning env e.loc
                (Printf.sprintf "%s prints an empty value here." (path_text e))
                "Supply the content, or guard an optional value with {% if %}."
          | _ -> ());
          out := Render_escape.text_of ~html:sc.html e.loc !out v
      | Structure.Element { name; attrs = a; children; self_closing; loc } ->
          within env loc (String.length name + 8);
          out :=
            Html.el ~attrs:(attrs env sc a) ~self_closing
              ~at:{ file = env.file; line = loc.line }
              name (nodes env sc children)
            :: !out
      | Structure.Raw_element { lang; attrs = a; body; loc } ->
          let text =
            match body with
            (* A script or style that prints nothing is its text as written. *)
            | [] -> ""
            | [ Structure.Lit s ] -> s
            | body ->
                String.concat ""
                  (List.map
                     (function
                       | Structure.Lit s -> s
                       | Structure.Hole e when lang = Lit.Js ->
                           Render_escape.json_literal e.loc (eval env sc e)
                       | Structure.Hole e ->
                           Render_escape.css_check e.loc
                             (Render_escape.scalar e.loc ~where:"a style element" (eval env sc e)))
                     body)
          in
          out :=
            Html.el ~attrs:(attrs env sc a)
              ~at:{ file = env.file; line = loc.line }
              (Lit.tag lang)
              [ Html.raw text ]
            :: !out
      | Structure.If { branches; else_; _ } -> (
          match List.find_opt (fun (c, _) -> V.truthy (eval env sc c)) branches with
          | Some (_, body) -> out := nodes_into env sc !out body
          | None -> Option.iter (fun b -> out := nodes_into env sc !out b) else_)
      | Structure.For { targets; iter; body; empty; uses_loop; loc } ->
          let items =
            match eval env sc iter with
            | V.List l -> l
            | V.Map _ -> refuse loc Map_loop
            | v -> refuse loc (Loop_needs_list (V.kind v))
          in
          let n = List.length items in
          if n = 0 then
            match empty with
            | Some b -> out := nodes_into env sc !out b
            | None ->
                empty_warning env loc
                  (Printf.sprintf "This loop over %s has nothing to loop over and no else."
                     (path_text iter))
                  "Add the items, or an {% else %} for the empty case."
          else
            List.iteri
              (fun i item ->
                within env loc 0;
                let inner = { vars = Strings.Tbl.create 1; parent = Some sc; html = sc.html } in
                (match (targets, item) with
                | One x, v -> Strings.Tbl.replace inner.vars x v
                | Pair (k, v), V.List [ a; c ] ->
                    Strings.Tbl.replace inner.vars k a;
                    Strings.Tbl.replace inner.vars v c
                | Pair _, _ ->
                    fail Tmpl_rules.render loc "Two loop names need pairs." "Loop over m | items.");
                if uses_loop then
                  Strings.Tbl.replace inner.vars "loop"
                    (V.Map
                       [
                         ("index", V.Int (i + 1));
                         ("index0", V.Int i);
                         ("first", V.Bool (i = 0));
                         ("last", V.Bool (i = n - 1));
                         ("length", V.Int n);
                       ]);
                out := nodes_into env inner !out body)
              items
      | Structure.Set { name; value; _ } -> Strings.Tbl.replace sc.vars name (eval env sc value)
      | Structure.Call_block { name; kwargs; body; loc } ->
          (* A call's body is a scope of its own, as a loop's is. *)
          let inner =
            nodes env { vars = Strings.Tbl.create 1; parent = Some sc; html = sc.html } body
          in
          out := List.rev_append (call env sc loc name kwargs (Some inner)) !out)
    ns;
  !out

let render env ~file ns =
  match nodes { env with file } { vars = Strings.Tbl.create 8; parent = None; html = true } ns with
  | html -> Ok html
  | exception Fail f -> Error (finding_of file f)

let json env ~file (parts : Structure.part list) =
  let sc = { vars = Strings.Tbl.create 4; parent = None; html = true } in
  let value e =
    match V.to_json (eval env sc e) with
    | Some j -> j
    | None ->
        fail Tmpl_rules.value e.loc "A component's HTML cannot go into structured data."
          "Pass the value itself."
  in
  match
    match
      List.filter (function Structure.Lit s -> String.trim s <> "" | Hole _ -> true) parts
    with
    (* Exactly one value: it keeps its JSON type. *)
    | [ Structure.Hole e ] -> value e
    | _ ->
        `String
          (String.concat ""
             (List.map
                (function
                  | Structure.Lit s -> s
                  | Structure.Hole e ->
                      Render_escape.scalar e.loc ~where:"a text in structured data" (eval env sc e))
                parts))
  with
  | j -> Ok j
  | exception Fail f -> Error (finding_of file f)

let raw env ~file ~(lang : Lit.lang) (parts : Structure.part list) =
  let sc = { vars = Strings.Tbl.create 4; parent = None; html = true } in
  match
    String.concat ""
      (List.map
         (function
           | Structure.Lit s -> s
           | Structure.Hole e when lang = Js -> Render_escape.json_literal e.loc (eval env sc e)
           | Structure.Hole e ->
               Render_escape.css_check e.loc
                 (Render_escape.scalar e.loc ~where:"a CSS file" (eval env sc e)))
         parts)
  with
  | s -> Ok s
  | exception Fail f -> Error (finding_of file f)

(* ── Tests ── *)

let%fixture tpl ?(file = "page.html") s =
  match Parser.parse ~file s with
  | Error d -> failwith d.message
  | Ok t -> ( match Structure.build t with Ok n -> n | Error d -> failwith d.message)

let%fixture page =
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

let%fixture site = V.Map [ ("name", V.Str "Site") ]

let%fixture comps () =
  [
    {
      Component.name = "card";
      nodes = tpl ~file:"card.html" "<a>{{ title }}{{ caller() }}</a>{{ site.name }}";
      inputs = [ "title" ];
      uses_caller = true;
      file = "card.html";
    };
    {
      Component.name = "pill";
      nodes = tpl ~file:"pill.html" "<b>{{ label | upper }}</b>";
      inputs = [ "label" ];
      uses_caller = false;
      file = "pill.html";
    };
  ]

let%fixture env () =
  {
    globals = [ ("page", page); ("site", site) ];
    components = comps ();
    site;
    record = ignore;
    warn = ignore;
    origin = "";
    file = "";
    depth = 0;
    functions = [];
    limit = (fun _ -> None);
  }

let%fixture r s = Result.map Html.to_string (render (env ()) ~file:"page.html" (tpl s))

let%test
    "a raw block between elements ships byte for byte and is still parsed for the checks; inside a \
     tag it is text, and an element it leaves open is refused" =
  let badge = "<a href='https://t.dev/b'  title=\"T\"><img src=x.svg alt=\"B\" ></a>{{ x }}" in
  let ok =
    match
      render (env ()) ~file:"page.html" (tpl ("<p>a</p>{% raw %}" ^ badge ^ "{% endraw %}"))
    with
    | Ok
        [
          Html.Element _;
          (Html.Verbatim (bytes, [ Html.Element { name = "a"; _ }; Html.Text _ ]) as v);
        ] ->
        bytes = badge && Html.compact [ v ] = badge
    | _ -> false
  in
  ok
  && r "<a title=\"{% raw %}{{ t }}{% endraw %}\">x</a>" = Ok "<a title=\"{{ t }}\">x</a>"
  && Result.is_error
       (Parser.parse ~file:"p" "{% raw %}<div>{% endraw %}</div>"
       |> Result.map Structure.build |> Result.join)

let%test "prints escape; markup from components does not" =
  r "<h1>{{ page.title }}</h1>{{ pill(label=page.tags | join(\", \")) }}"
  = Ok "<h1>Tom &amp; &lt;Jerry&gt;</h1><b>A, B</b>"

let%test "call blocks pass their body; components see their inputs and site only" =
  r "{% call card(title=page.hero.alt) %}<i>{{ page.price }}</i>{% endcall %}"
  = Ok "<a>A hero<i>990</i></a>Site"

let%test "component output is marked with its origin; a slot keeps the caller's" =
  let env = env () in
  let rec shape = function
    | Html.Origin (o, l) -> Printf.sprintf "%s(%s)" (if o = "" then "page" else o) (shapes l)
    | Html.Element { name; children; _ } -> name ^ "[" ^ shapes children ^ "]"
    | _ -> "."
  and shapes l = String.concat "" (List.map shape l) in
  match render env ~file:"page.html" (tpl "{% call card(title=1) %}<i></i>{% endcall %}") with
  | Ok l -> shapes l = "card(a[.page(i[])].)"
  | Error _ -> false

let%test "every element carries the file and line it was written at, in components and slots" =
  let rec ats = function
    | Html.Origin (_, l) -> List.concat_map ats l
    | Html.Element { name; at; children; _ } ->
        (name, at.Html.file, at.line) :: List.concat_map ats children
    | _ -> []
  in
  match
    render (env ()) ~file:"page.html"
      (tpl "<p>\n{% call card(title=1) %}\n<i></i>{% endcall %}</p>\n<style>a{}</style>")
  with
  | Ok l ->
      List.concat_map ats l
      = [
          ("p", "page.html", 1);
          ("a", "card.html", 1);
          ("i", "page.html", 3);
          ("style", "page.html", 4);
        ]
  | Error _ -> false

let%test "loops, loop variables, empty else, selectattr" =
  r
    "{% for p in page.posts | rejectattr(\"draft\") %}{{ loop.index }}{{ p.t }}{% endfor %}{% for \
     x in [] %}{% else %}none{% endfor %}"
  = Ok "1ynone"

let%test "a missing value is a located finding with the path" =
  match r "\n  {{ page.hero.title }}" with
  | Error { rule; location = Some { at = Some { line = 2; _ }; _ }; message; _ } ->
      rule = Rule.id Tmpl_rules.bindings && message = "page.hero.title is not set."
  | _ -> false

let%test "a typo gets the closest key, worded as the checker words it" =
  match r "{{ page.titel }}" with
  | Error d ->
      d.fix
      = "Did you mean page.title? Otherwise add \"titel\" to the config, or guard it with {% if \
         page.titel is defined %}."
  | Ok _ -> false

let%test "printing a list or a boolean is an error" =
  match (r "{{ page.tags }}", r "{{ true }}") with
  | Error a, Error b -> a.rule = Rule.id Tmpl_rules.value && b.rule = Rule.id Tmpl_rules.value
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
  (* a field of a string is not there either *)
  && r "{% if page.title.src is defined %}a{% else %}b{% endif %}" = Ok "b"

let%test "an unknown component names the file to add" =
  match r "{{ hero(x=1) }}" with
  | Error d -> d.fix = "Add _shared/hero/hero.html, or check the name."
  | Ok _ -> false

let%test "tojson is safe inside HTML" =
  r "{{ {\"a\": \"</script>&\"} | tojson }}"
  = Ok "{&#34;a&#34;:&#34;\\u003c\\u002fscript\\u003e\\u0026&#34;}"

(* ── Escaping by context (5.5): one test per context, and the break-out attempts ── *)

let%fixture ctx_page =
  V.Map
    [
      ("evil", V.Str "</script><script>alert(1)</script>\xe2\x80\xa8");
      ("q", V.Str "a\"b'c<d>&");
      ("js", V.Str "javascript:alert(1)");
      ("data", V.Str "data:text/html,x");
      ("ok", V.Str "/pricing/#faq");
      ("mail", V.Str "mailto:a@b.c");
      ("feed", V.Str "webcal://x.example/moon.ics");
      ("apos", V.Str "o'neil.html");
      ("amp", V.Str "a&b.html");
      ("amp_scheme", V.Str "java&script:x");
      ("color", V.Str "red");
      ("star", V.Str "*x");
      ("slash", V.Str "1/");
      ("css", V.Str "red;}body{display:none");
      ("paren", V.Str "url(x");
      ("bracket", V.Str "a]");
      ("calc", V.Str "calc((1px + 2px) * var(--x))");
      ("n", V.Int 3);
      ("xs", V.List [ V.Int 1; V.Str "<" ]);
      ("m", V.Map [ ("k", V.Bool true) ]);
    ]

let%fixture rc s =
  Result.map Html.to_string
    (render
       { (env ()) with globals = [ ("page", ctx_page); ("site", site) ] }
       ~file:"p.html" (tpl s))

let%fixture rc_fix s = match rc s with Error d -> d.fix | Ok out -> "(rendered) " ^ out

let%test "HTML text and attributes escape all five characters" =
  rc {|<p title="{{ page.q }}">{{ page.q }}</p>|}
  = Ok {|<p title="a&#34;b&#39;c&lt;d&gt;&amp;">a&#34;b&#39;c&lt;d&gt;&amp;</p>|}

let%test "scripts get JSON literals that cannot close the tag" =
  rc
    "<script>const s = {{ page.evil }}, n = {{ page.n }}, xs = {{ page.xs }}, m = {{ page.m \
     }};</script>"
  = Ok
      "<script>const s = \
       \"\\u003c\\u002fscript\\u003e\\u003cscript\\u003ealert(1)\\u003c\\u002fscript\\u003e\\u2028\", \
       n = 3, xs = [1,\"\\u003c\"], m = {\"k\":true};</script>"

let%test "URL attributes refuse unsafe schemes" =
  rc_fix {|<a href="{{ page.js }}"></a>|}
  = "Use a relative path, #fragment, http(s), mailto, tel, sms or webcal."
  && rc_fix {|<img src="{{ page.data }}">|}
     = "Use a relative path, #fragment, http(s), mailto, tel, sms or webcal."
  && rc {|<a href="{{ page.ok }}"></a><a href="{{ page.mail }}"></a>|}
     = Ok {|<a href="/pricing/#faq"></a><a href="mailto:a@b.c"></a>|}
  && rc {|<a href="{{ page.feed }}"></a>|} = Ok {|<a href="webcal://x.example/moon.ics"></a>|}
  (* a reference where the scheme is read decodes to one: refused *)
  && Result.is_error (rc {|<a href="&#106;avascript:{{ page.color }}"></a>|})
  && Result.is_error (rc {|<a href="javascript&colon;{{ page.color }}"></a>|})
  && rc {|<a href="/p?a=1&amp;b={{ page.n }}"></a>|} = Ok {|<a href="/p?a=1&amp;b=3"></a>|}
  (* a value's own characters are checked as the browser reads them, not as escaped *)
  && rc {|<a href="{{ page.apos }}"></a>|} = Ok {|<a href="o&#39;neil.html"></a>|}
  && rc {|<a href="{{ page.amp }}"></a>|} = Ok {|<a href="a&amp;b.html"></a>|}
  && Result.is_error (rc {|<a href="{{ page.amp_scheme }}"></a>|})

let%test "CSS values cannot break out of their declaration" =
  rc {|<p style="color: {{ page.color }}"></p><style>a{color:{{ page.color }}}</style>|}
  = Ok {|<p style="color: red"></p><style>a{color:red}</style>|}
  && rc_fix {|<p style="color: {{ page.css }}"></p>|}
     = "Keep CSS values plain (a colour, a length, a URL path); pass anything else as a custom \
        property's simple value."
  && Result.is_error (rc "<style>a{width:calc(1px /{{ page.star }})}</style>")
  && Result.is_error (rc "<style>a{width:calc({{ page.slash }}*2)}</style>")
  && rc_fix "<style>a{color:{{ page.css }}}</style>"
     = "Keep CSS values plain (a colour, a length, a URL path); pass anything else as a custom \
        property's simple value."
  (* an open parenthesis or bracket would swallow what follows it; a balanced one is a value *)
  && Result.is_error (rc "<style>a{background:{{ page.paren }}}</style>")
  && Result.is_error (rc {|<p style="color: {{ page.paren }}"></p>|})
  && Result.is_error (rc "<style>a{grid-area:{{ page.bracket }}}</style>")
  && rc "<style>a{width:{{ page.calc }}}</style>"
     = Ok "<style>a{width:calc((1px + 2px) * var(--x))}</style>"

let%test "component output never lands in an attribute (refused before rendering)" =
  match tpl {|<a title="{{ 'x' if page.n else pill(label='y') }}"></a>|} with
  | _ -> false
  | exception Failure m -> m = "A component's HTML cannot go into an attribute."

let%test "JS files get JSON literals, CSS files plain values" =
  let env =
    {
      globals = [ ("page", V.Map [ ("brand", V.Str "A</script>"); ("c", V.Str "red") ]) ];
      components = [];
      site = V.Map [];
      record = ignore;
      warn = ignore;
      origin = "";
      file = "";
      depth = 0;
      functions = [];
      limit = (fun _ -> None);
    }
  in
  let parts s lang =
    match Result.bind (Parser.parse ~file:"f" s) (Structure.build_raw ~lang) with
    | Ok p -> p
    | Error d -> failwith d.message
  in
  raw env ~file:"page.js" ~lang:Js (parts "const b = {{ page.brand }};" Js)
  = Ok "const b = \"A\\u003c\\u002fscript\\u003e\";"
  && raw env ~file:"page.css" ~lang:Css (parts "a{color:{{ page.c }}}" Css) = Ok "a{color:red}"

let%test "an error inside a component is located in the component's file" =
  (match r "<p>{{ pill(label=page.tags) }}</p>" with
    | Error { location = Some { file; _ }; _ } -> file = "pill.html"
    | _ -> false)
  &&
  match r "<p>{{ pill(label=page.nope_never) }}</p>" with
  | Error { location = Some { file; _ }; _ } -> file = "page.html"
  | _ -> false

let%test "is defined asks for the path, and a failure elsewhere still fails" =
  r "{% if page.hero.nope is defined %}y{% else %}n{% endif %}" = Ok "n"
  && Result.is_error (r "{% if (1 % 0) is defined %}y{% endif %}")

let%test "string filters and slices count letters, not bytes" =
  let p = V.Map [ ("w", V.Str "Éclair") ] in
  let r s =
    Result.map Html.to_string
      (render (make_env ~globals:[ ("page", p) ] ~site:(V.Map []) ()) ~file:"p.html" (tpl s))
  in
  r
    "{{ page.w | length }} {{ page.w | reverse }} {{ page.w[:2] }} {{ page.w | upper }} {{ page.w \
     | lower }}"
  = Ok "6 rialcÉ Éc ÉCLAIR éclair"

let%test "indexes count from either end; out of range is None, never an exception" =
  nth [ 1; 2; 3 ] (-1) = Some 3
  && nth [ 1; 2; 3 ] (-3) = Some 1
  && nth [ 1; 2; 3 ] (-10) = None
  && nth [ 1; 2; 3 ] 3 = None
  && nth [] 0 = None

let%test "sort: ascending, without case by default; reverse and case_sensitive as in Jinja" =
  let env =
    make_env
      ~globals:[ ("page", V.Map [ ("w", V.List [ V.Str "b"; V.Str "A"; V.Str "c"; V.Str "B" ]) ]) ]
      ~site ()
  in
  let r s = Result.map Html.to_string (render env ~file:"p.html" (tpl s)) in
  r {|{{ page.w | sort | join(",") }}|} = Ok "A,b,B,c"
  && r {|{{ page.w | sort(reverse=true) | join(",") }}|} = Ok "c,b,B,A"
  && r {|{{ page.w | sort(case_sensitive=true) | join(",") }}|} = Ok "A,B,b,c"

let%test "modulo follows Jinja (Python): the result takes the divisor's sign" =
  floor_mod (-7) 3 = 2
  && floor_mod 7 (-3) = -2
  && floor_mod 7 3 = 1
  && floor_mod (-1) min_int = -1
  && floor_mod 1 min_int = min_int + 1
  && floor_mod max_int max_int = 0
  && floor_mod (-6) 3 = 0
  && floor_rem (-7.5) 2. = 0.5
  && floor_rem 7.5 (-2.) = -0.5
  && floor_rem 4. 2. = 0.

let%test "a JS literal cannot leave a regex, a quoted string or a template literal" =
  let env =
    make_env ~globals:[ ("page", V.Map [ ("v", V.Str "a/';`${x}") ]) ] ~site:(V.Map []) ()
  in
  match Result.bind (Parser.parse ~file:"x.js" "{{ page.v }}") (Structure.build_raw ~lang:Js) with
  | Ok parts -> raw env ~file:"x.js" ~lang:Js parts = Ok {|"a\u002f\u0027;\u0060\u0024{x}"|}
  | Error _ -> false

let%test "a CSS value cannot open or close a comment" =
  let env = make_env ~globals:[ ("page", V.Map [ ("c", V.Str "red/*") ]) ] ~site:(V.Map []) () in
  match
    Result.bind (Parser.parse ~file:"x.css" "a{color:{{ page.c }}}") (Structure.build_raw ~lang:Css)
  with
  | Ok parts -> Result.is_error (raw env ~file:"x.css" ~lang:Css parts)
  | Error _ -> false

let%test "replace with an empty pattern and integer overflow behave as Jinja would, or are findings"
    =
  let env = make_env ~globals:[ ("page", V.Map [ ("big", V.Int max_int) ]) ] ~site:(V.Map []) () in
  let r s = Result.map Html.to_string (render env ~file:"p.html" (tpl s)) in
  r {|{{ "ab" | replace("", "-") }}|} = Ok "-a-b-"
  && Result.is_error (r "{{ page.big + 1 }}")
  && Result.is_error (r "{{ page.big * 2 }}")
  && r "{{ page.big - 1 }}" = Ok (string_of_int (max_int - 1))

let%prop
    "renders whatever structures, to a page or a finding [budget 400ms: 500 generated templates]" =
  let comps = comps () in
  let env =
    make_env
      ~globals:
        [
          ( "page",
            V.Map
              [
                ("x", V.Str "a/';`${x}</script>");
                ("tags", V.List [ V.Str "t" ]);
                ("n", V.Int max_int);
              ] );
          ("site", V.Map []);
          ("xs", V.List [ V.Int 1; V.Float 0.5 ]);
        ]
      ~site:(V.Map []) ~components:comps ()
  in
  Fennec_hunt_prop.forall ~count:500 Lfm_testkit.template_gen (fun s ->
      match Result.bind (Parser.parse ~file:"p.html" s) Structure.build with
      | Ok nodes -> ( match render env ~file:"p.html" nodes with Ok _ | Error _ -> true)
      | Error _ -> true)

let%test "a single-quoted value keeps its double quotes inside its value" =
  let env =
    make_env
      ~globals:[ ("page", V.Map [ ("x", V.Str "a onfocus=alert(1) b") ]) ]
      ~site:(V.Map []) ()
  in
  match
    Result.map Html.to_string
      (render env ~file:"p.html" (tpl {|<div data-cfg='{"name": "{{ page.x }}"}'></div>|}))
  with
  | Ok out -> out = {|<div data-cfg="{&#34;name&#34;: &#34;a onfocus=alert(1) b&#34;}"></div>|}
  | Error _ -> false

let%test "modulo by a float zero is a finding; big integers order exactly; trim takes any space" =
  let env = make_env ~globals:[ ("page", V.Map []) ] ~site:(V.Map []) () in
  let r s = Result.map Html.to_string (render env ~file:"p.html" (tpl s)) in
  Result.is_error (r "{{ 5 % 0.0 }}")
  && r "{% if 9007199254740993 > 9007199254740992 %}more{% endif %}" = Ok "more"
  && r "{{ \"\\u00a0 x\\u3000\" | trim }}" = Ok "x"

(* ── Escaping, attacked (5.5): hostile values in every context, the output read back ── *)

let%fixture hostile_pieces =
  [
    "\"";
    "'";
    "<";
    ">";
    "&";
    "</script>";
    "</style>";
    "</p>";
    "<!--";
    "-->";
    "--!>";
    "/";
    "*/";
    "/*";
    "`";
    "${";
    "}";
    ";";
    "\\";
    "\n";
    "\x0c";
    "javascript:";
    "JAVASCRIPT:";
    " onerror=";
    " ";
    "=";
    "&quot;";
    "&#34;";
    "\xe2\x80\xa8";
    "<svg>";
    "x";
  ]

(* Each context: a template with one hole, and what its output must still be when read back. *)
let%fixture contexts () : (string * (Structure.node list -> bool)) list =
  let one_text = function [ Structure.Text _ ] | [] -> true | _ -> false in
  let only_attr name ok_kids = function
    | [ Structure.Element { attrs = [ Structure.Attr { name = n; _ } ]; children; _ } ] ->
        n = name && ok_kids children
    | _ -> false
  in
  let script_with pre post = function
    | [ Structure.Raw_element { lang = Js; body = [ Structure.Lit b ]; _ } ] ->
        String.starts_with ~prefix:pre b && String.ends_with ~suffix:post b
        &&
        let lit =
          String.sub b (String.length pre) (String.length b - String.length pre - String.length post)
        in
        let t = Lit.create ~lang:Js () in
        Lit.feed t lit;
        Lit.where t = In_code
    | _ -> false
  in
  [
    ( "<p>{{ page.v }}</p>",
      function
      | [ Structure.Element { name = "p"; children; attrs = []; _ } ] -> one_text children
      | _ -> false );
    ({|<a title="{{ page.v }}">x</a>|}, only_attr "title" one_text);
    ({|<a title='{{ page.v }}'>x</a>|}, only_attr "title" one_text);
    ({|<a href="/p?q={{ page.v }}">x</a>|}, only_attr "href" one_text);
    ({|<img srcset="a.png 1x, {{ page.v }} 2x">|}, only_attr "srcset" one_text);
    ( "<script>const a = {{ page.v }}; const b = 1;</script>",
      script_with "const a = " "; const b = 1;" );
    ( "<style>a{color:{{ page.v }}}</style>",
      function
      | [ Structure.Raw_element { lang = Css; body = [ Structure.Lit b ]; _ } ] ->
          String.length b > 0
          && b.[String.length b - 1] = '}'
          && List.length (String.split_on_char '{' b) = 2
      | _ -> false );
    ({|<p style="color:{{ page.v }}">x</p>|}, only_attr "style" one_text);
    (* inside a block, inside SVG text, and inside a brace: the same one text node *)
    ( "{% if true %}<p>{{ page.v }}</p>{% endif %}",
      function
      | [ Structure.Element { name = "p"; children; attrs = []; _ } ] -> one_text children
      | _ -> false );
    ( "<svg><text>{{ page.v }}</text></svg>",
      function
      | [
          Structure.Element
            { name = "svg"; children = [ Structure.Element { name = "text"; children; _ } ]; _ };
        ] ->
          one_text children
      | _ -> false );
    ( "<p>{ {{ page.v }} }</p>",
      function
      | [ Structure.Element { name = "p"; children; attrs = []; _ } ] -> one_text children
      | _ -> false );
  ]

(* The property below accepts a refusal; this keeps it honest: an ordinary value renders in every
   context, in its shape. *)
let%test "an ordinary value renders in every context the property checks" =
  let contexts = contexts () in
  let env = make_env ~globals:[ ("page", V.Map [ ("v", V.Str "x1") ]) ] ~site:(V.Map []) () in
  List.for_all
    (fun (src, shape) ->
      match render env ~file:"p.html" (tpl src) with
      | Error _ -> false
      | Ok html -> (
          match
            Result.bind (Parser.parse ~file:"out.html" (Html.to_string html)) Structure.build
          with
          | Ok nodes -> shape nodes
          | Error _ -> false))
    contexts

let%prop
    "no value leaves its context, in any context [budget 1500ms: 400 hostile values × 11 contexts]"
    =
  let contexts = contexts () in
  Fennec_hunt_prop.forall ~count:400
    Fennec_hunt_prop.Gen.(
      map (String.concat "") (list_size (int_range 1 6) (oneof_list hostile_pieces)))
    (fun v ->
      let env = make_env ~globals:[ ("page", V.Map [ ("v", V.Str v) ]) ] ~site:(V.Map []) () in
      List.for_all
        (fun (src, shape) ->
          match render env ~file:"p.html" (tpl src) with
          | Error _ -> true (* refused: nothing shipped *)
          | Ok html -> (
              let out = Html.to_string html in
              match Result.bind (Parser.parse ~file:"out.html" out) Structure.build with
              | Ok nodes -> shape nodes
              | Error _ -> false))
        contexts)

let%test "template.empty: a blank value and a loop over nothing without else, each told" =
  let found = ref [] in
  let env =
    {
      (env ()) with
      globals = [ ("page", V.Map [ ("t", V.Str " "); ("items", V.List []) ]); ("site", site) ];
      warn = (fun d -> found := d :: !found);
    }
  in
  let run s = ignore (render env ~file:"page.html" (tpl s)) in
  run "<h1>{{ page.t }}</h1>{% for i in page.items %}<p>{{ i }}</p>{% endfor %}";
  let two = List.length !found = 2 in
  found := [];
  run "{% for i in page.items %}<p>{{ i }}</p>{% else %}<p>None yet.</p>{% endfor %}";
  two && !found = []

(* ── The printable dialect (6.6) ── *)

let%fixture printable s =
  match Result.bind (Parser.parse ~file:"printable.html" s) Structure.build with
  | Error d -> Error d.message
  | Ok ns -> (
      let env =
        make_env ~functions:[ Func.range ]
          ~globals:[ ("data", V.Map [ ("xs", V.List [ V.Int 1; V.Int 2; V.Int 3 ]) ]) ]
          ~site:(V.Map []) ()
      in
      match
        Check.page ~functions:[ Func.range ]
          ~globals:[ ("data", V.Map [ ("xs", V.List [ V.Int 1; V.Int 2; V.Int 3 ]) ]) ]
          ~file:"printable.html" ~page:(V.Map []) ~site:(Check.shape_of (V.Map [])) ~components:[]
          ns
      with
      | d :: _ -> Error d.message
      | [] ->
          Result.map_error
            (fun (d : Diagnostic.t) -> d.message)
            (Result.map Html.to_string (render env ~file:"printable.html" ns)))

let%test "a printable loops with range and groups with batch, as in Jinja" =
  printable "{% for i in range(1, 4) %}<i>{{ i }}</i>{% endfor %}" = Ok "<i>1</i><i>2</i><i>3</i>"
  && printable "{% for row in data.xs | batch(2) %}<p>{{ row | join(\",\") }}</p>{% endfor %}"
     = Ok "<p>1,2</p><p>3</p>"
  && printable "{% for i in range(stop=2, start=0) %}{{ i }}{% endfor %}" = Ok "01"

let%test "a printable's function mistakes are findings before rendering" =
  printable "{{ range(1, 2, 3, 4) }}" = Error "range takes at most 3 arguments, not 4."
  && printable "{{ range(top=3) }}" = Error "range has no argument top."
  && printable "{{ data.xs | batch(\"2\") }}"
     = Error "batch's size is a string, not a whole number."
  && printable "{% for i in range(20000) %}{% endfor %}"
     = Error "range gives 20000 numbers here; a printable loops at most 10000 times."

let%test "pages have neither range nor batch, and a printable binds none of its globals" =
  let msg file s = match Parser.parse ~file s with Error d -> d.message | Ok _ -> "parsed" in
  msg "page.html" "{{ range(3) }}" = "range() is not in the subset."
  && msg "page.html" "{{ x | batch(3) }}" = "batch is not one of the fifteen filters."
  && msg "printable.html" "{% set data = 1 %}"
     = "data is a name templates already have; it cannot be bound."
  && msg "printable.html" "{{ sudoku(seed=1, \"hard\") }}"
     = "A positional argument follows a named one."

let%test "~ joins text and numbers as Jinja does; a list or a boolean is still refused" =
  r {|{{ "Price " ~ page.price ~ " of " ~ 3 ~ ", " ~ 0.5 }}|} = Ok "Price 990 of 3, 0.5"
  && Result.is_error (r {|{{ "x" ~ page.tags }}|})
  && Result.is_error (r {|{{ "x" ~ page.posts[0].draft }}|})

let%test "an attribute block may follow the tag name directly, as Jinja authors write it" =
  r {|<p{% if page.price %} class="paid"{% endif %}>x</p>|} = Ok {|<p class="paid">x</p>|}
  && r {|<p{% if not page.price %} class="free"{% endif %}>x</p>|} = Ok {|<p>x</p>|}

let%test "template text, Unicode whitespace and case conversions follow Jinja" =
  r "a\012{{- 1\012+ 2 -}}\012b" = Ok "a3b"
  && r "a {{- 1 -}}　b" = Ok "a1b"
  && r "{{ 'İΣΟΣ' | lower }}{{ 'ﬃß' | upper }}" = Ok "i̇σοςFFISS"
  && r "{{ 'ΆΣ ΑΣ́Α' | lower }}" = Ok "άς ασ́α"

let%test "Jinja decimal display and typed JSON preserve negative zero and float type" =
  r "{{ 0.00000001 }} {{ 10000000000000000.0 }}" = Ok "0.00000001 10000000000000000.0"
  && r "{{ [8.0, -0.0, 0.00000001] | tojson }}" = Ok "[8.0,-0.0,1e-8]"
  && r "{{ '/' | tojson | length }}" = Ok "3"
  && r "{{ 'yes' if true == 1 and false == 0.0 else 'no' }}" = Ok "yes"

let%test "refuse only ambiguous remainders, membership and sort order with a positioned fix" =
  let refused s =
    match r s with
    | Error { location = Some { at = Some { line = 1; column }; _ }; fix; _ } ->
        column > 0 && fix <> ""
    | _ -> false
  in
  refused "{{ 7 % -3 }}" && refused "{{ -7.5 % 2 }}"
  && r "{{ -7 % 3 }} {{ 7.5 % 2 }}" = Ok "2 1.5"
  && refused "{{ 'y' if 1 in '123' else 'n' }}"
  && r "{{ 'y' if '1' in '123' else 'n' }}" = Ok "y"
  && refused "{{ ['ä','Ä','b'] | sort | join }}"
  && r "{{ ['ä','Ä','b'] | sort(case_sensitive=true) | join }}" = Ok "bÄä"

let%test
    "the accepted language agrees with MiniJinja [budget 1500ms: about 10,800 streamed \
     differential renders]" =
  Differential.run ~render:(fun ~file ~globals ~components ns ->
      let site = Strings.assoc "site" globals in
      let env = make_env ~globals ~components ~site () in
      let sc = { vars = Strings.Tbl.create 8; parent = None; html = false } in
      try Ok (Html.to_string (nodes { env with file } sc ns))
      with Fail f -> Error (finding_of file f))
