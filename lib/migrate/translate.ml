(* Go lfm templates to lfm's Jinja subset. The Go dot is resolved statically: at the top of a page it
   is the page's config, inside range and with the current element, inside a partial whatever the
   call passed. Partials become components whose inputs are the fields they read of their dot, or are
   written in place. A small Jinja tree is built and printed, then read back by lfm's own parser. *)

open Jinja_tree
open Jinja_fold
open Jinja_html
include Translate_scope
open Go_dot

let external_key = Go_dot.external_key
let is_external = Go_dot.is_external

(* ── Pipelines ── *)

(* ── Shapes, for range and slice ── *)

let rec static st = function
  | V "page" when not st.pg.printable -> Some st.pg.data
  | V "data" when st.pg.printable -> Some st.pg.data
  | A (V "page", f) when List.mem_assoc f st.pg.renames ->
      static st (A (V "page", List.assoc f st.pg.renames))
  | A (A (V "page", "commerce"), "offers") -> static st (A (V "page", "offers"))
  | A (e, f) -> ( match static st e with Some (`Assoc l) -> List.assoc_opt f l | _ -> None)
  | I (e, N n) -> (
      match (static st e, int_of_string_opt n) with
      | Some (`List l), Some k when k >= 0 && k < List.length l -> Some (List.nth l k)
      | _ -> None)
  | I (e, S k) -> static st (A (e, k))
  | _ -> None

let path_ex = function V _ | A _ | I _ -> true | _ -> false

(* Every value an expression can hold, from the page's data and the data each loop walks; [None]
   where a field is missing from one of them. [None] overall when not known. *)
let rec values st e : J.t option list option =
  match e with
  | V v when Hashtbl.mem st.elems v -> Some (Hashtbl.find st.elems v)
  | A (e', f) ->
      Option.map
        (List.map (function Some (`Assoc l) -> List.assoc_opt f l | _ -> None))
        (values st e')
  | I (e', k) when match k with S _ | N _ -> false | _ -> true ->
      (* A lookup by a computed key: any of the values there. *)
      Option.map
        (List.concat_map (function
          | Some (`Assoc l) -> List.map (fun (_, v) -> Some v) l
          | Some (`List l) -> List.map Option.some l
          | _ -> [ None ]))
        (values st e')
  | _ -> ( match static st e with Some v -> Some [ Some v ] | None -> None)

(* A value that differs from item to item: read from a loop's items or by a computed key. *)
let rec varied st = function
  | V v -> Hashtbl.mem st.elems v
  | A (e, _) -> varied st e
  | I (e, k) -> ( match k with S _ | N _ -> varied st e | _ -> true)
  | _ -> false

(* What a loop walks, as the values of its variable. *)
let elements st iter =
  Option.map
    (List.concat_map (function
      | Some (`List l) -> List.map Option.some l
      | Some (`Assoc l) -> List.map (fun (_, v) -> Some v) l
      | _ -> []))
    (values st iter)

(* A field some values lack, or all: Go read it as empty; lfm asks first whether it is there. *)
let guard ?(component = false) st c =
  (* Each level that some value lacks is asked for, outermost first: lfm reads none of a missing
     value's fields. In a component the callers' values are not known here, so every field level
     of a condition is asked for. *)
  let rec prefixes = function A (e, f) -> prefixes e @ [ A (e, f) ] | _ -> [] in
  let lacking =
    List.filter
      (fun p -> match values st p with Some vs -> List.mem None vs | None -> component)
      (prefixes c)
  in
  if lacking = [] then c else List.fold_right (fun p acc -> Bin ("and", Defined p, acc)) lacking c

(* A read of a field some items a loop walks lack: Go never reached it there (a missing key stopped its build),
   so it is that value where there is one, else nothing. lfm checks every read against every
   value, so it asks. *)

let rec optional ?(defined = []) st e =
  let o = optional ~defined st in
  match e with
  | A _ when path_ex e && varied st e -> (
      let rec prefixes = function A (e, f) -> prefixes e @ [ A (e, f) ] | _ -> [] in
      (* Null in every item: whatever guards it, it prints nothing. *)
      if
        match values st e with
        | Some (_ :: _ as vs) -> List.for_all (fun v -> v = Some `Null) vs
        | _ -> false
      then S ""
      else
        let lacking =
          List.filter
            (fun p ->
              (not (List.mem p defined))
              && match values st p with Some vs -> List.mem None vs | None -> false)
            (prefixes e)
        in
        match lacking with
        | [] -> e
        | p :: rest ->
            let c = List.fold_left (fun acc p -> Bin ("and", acc, Defined p)) (Defined p) rest in
            Cond (c, e, S ""))
  | I (e, k) -> I (o e, o k)
  | Bin (op, a, b) -> Bin (op, o a, o b)
  | Not e -> Not (o e)
  | Cond (c, a, b) -> Cond (c, o a, o b)
  | Flt (e, n, args) -> Flt (o e, n, List.map o args)
  | M kvs -> M (List.map (fun (k, v) -> (k, o v)) kvs)
  | e -> e

(* What a condition asks is defined, so its branch need not ask again. *)
let rec asked = function Bin ("and", a, b) -> asked a @ asked b | Defined p -> [ p ] | _ -> []

(* Go prints a boolean as true or false; lfm prints only strings and numbers. *)
let boolean st e =
  match values st e with
  | Some (_ :: _ as vs) -> List.for_all (function Some (`Bool _) -> true | _ -> false) vs
  | _ -> false

(* Go slices a text by bytes, lfm by characters: a byte offset into a known text as the characters
   before it. *)
let char_offset line text = function
  | N n as e -> (
      match int_of_string_opt n with
      | Some b when b >= 0 && b <= String.length text ->
          if b < String.length text && Char.code text.[b] land 0xC0 = 0x80 then
            refuse line
              (Printf.sprintf "slice cuts the text %S inside a character at byte %d." text b)
              "Cut it between characters."
          else
            let k = ref 0 in
            for i = 0 to b - 1 do
              if Char.code text.[i] land 0xC0 <> 0x80 then incr k
            done;
            if !k = b then e else N (string_of_int !k)
      | _ ->
          refuse line
            (Printf.sprintf "slice reaches past the text %S." text)
            "Slice within the text.")
  | _ ->
      refuse line
        (Printf.sprintf "slice cuts the text %S at a computed byte offset." text)
        "Cut it at a fixed offset, or keep the parts apart in the data."

let num_ex n = N n

let rec arg st env line (a : G.arg) =
  match a with
  | G.Dot -> whole st env line env.dot
  | G.Field (None, fs) -> resolve st env line env.dot fs
  | G.Field (Some (G.Var ""), fs) -> resolve st env line env.root fs
  | G.Field (Some (G.Var v), fs) -> (
      match var st env line v with
      | V "edition" -> edition st line (V "edition") fs
      | e -> chain st e fs)
  | G.Field (Some G.Dot, fs) -> resolve st env line env.dot fs
  | G.Field (Some b, fs) -> chain st (arg st env line b) fs
  | G.Var "" -> whole st env line env.root
  | G.Var v -> var st env line v
  | G.Str s -> S s
  | G.Num n -> num_ex n
  | G.Bool b -> B b
  | G.Nil -> Null
  | G.Ident f -> call st env line f []
  | G.Paren p -> pipe st env line p

and var _st env line v =
  match List.assoc_opt v env.vars with
  | Some e -> e
  | None -> refuse line (Printf.sprintf "$%s is not declared here." v) "Declare it before its use."

and pipe st env line (p : G.pipeline) =
  List.fold_left
    (fun piped cmd ->
      match (cmd, piped) with
      | [ a ], None -> Some (arg st env line a)
      | G.Field (base, fs) :: margs, _
        when st.pg.printable && fs <> []
             && List.mem (List.nth fs (List.length fs - 1)) [ "Is"; "Option" ] ->
          let prefix = List.filteri (fun i _ -> i < List.length fs - 1) fs in
          let target = arg st env line (G.Field (base, prefix)) in
          let args = List.map (arg st env line) margs @ Option.to_list piped in
          Some (method_ st line target (List.nth fs (List.length fs - 1)) args)
      | G.Ident f :: args, _ ->
          let args = List.map (arg st env line) args in
          Some (call st env line f (args @ Option.to_list piped))
      | _, Some _ ->
          refuse line "A value is piped into something that is not a function."
            "Call a function there."
      | _ -> refuse line "A command has arguments but no function." "Name the function first.")
    None p.cmds
  |> function
  | Some e -> e
  | None -> refuse line "An empty pipeline." "Write a value."

(* Go's Edition methods: Is names a value of some axis, Option an axis. *)
and method_ st line target m args =
  match (m, args) with
  | "Is", [ S v ] -> (
      let v = String.lowercase_ascii v in
      match
        List.find_opt
          (fun (_, values) -> List.mem v (List.map String.lowercase_ascii values))
          st.pg.variants
      with
      | Some (axis, _) -> Bin ("==", A (target, String.lowercase_ascii axis), S v)
      | None ->
          refuse line
            (Printf.sprintf "No axis of the printable has the value %s." v)
            "Name the value as the concept's Editions list it.")
  | "Option", [ S axis ] -> A (target, String.lowercase_ascii axis)
  | _ -> refuse line ("." ^ m ^ " with these values has no translation.") "Test the axis by name."

and call st _env line f args =
  let bin op = function
    | [ a; b ] -> Bin (op, a, b)
    | _ -> refuse line (f ^ " takes two values here.") "Compare two values."
  in
  let rec fold_bin op = function
    | [ a ] -> a
    | a :: rest -> Bin (op, a, fold_bin op rest)
    | [] -> refuse line (f ^ " takes values.") "Give it values."
  in
  match (f, args) with
  | "eq", a :: (_ :: _ as bs) -> fold_bin "or" (List.map (fun b -> Bin ("==", a, b)) bs)
  | "ne", _ -> bin "!=" args
  | "lt", _ -> bin "<" args
  | "le", _ -> bin "<=" args
  | "gt", _ -> bin ">" args
  | "ge", _ -> bin ">=" args
  | "and", _ :: _ :: _ -> fold_bin "and" args
  | "or", _ :: _ :: _ -> fold_bin "or" args
  | "not", [ a ] -> Not a
  | "index", [ (M _ as x); k ] when x = urls_map st -> (
      (* Only the urls the key can name, when the data says which: else all of them. *)
      let all = match x with M kvs -> kvs | _ -> [] in
      match values st k with
      | Some vs when vs <> [] && List.for_all (function Some (`String _) -> true | _ -> false) vs
        -> (
          let names = List.filter_map (function Some (`String n) -> Some n | _ -> None) vs in
          let kvs = List.filter (fun (n, _) -> List.mem n names) all in
          match kvs with [ (n, v) ] when k = S n -> v | _ -> I (M kvs, k))
      | _ -> I (x, k))
  | "index", x :: keys ->
      List.fold_left
        (fun e k -> match k with S s when is_ident s -> A (e, s) | k -> I (e, k))
        x keys
  | "slice", x :: bounds when List.length bounds <= 2 -> (
      let bounds =
        match static st x with
        | Some (`String text) when not (String.for_all (fun c -> Char.code c < 128) text) ->
            List.map (char_offset line text) bounds
        | _ -> bounds
      in
      match bounds with
      | [ a ] -> Sl (x, Some a, None)
      | [ a; b ] -> Sl (x, Some a, Some b)
      | _ -> x)
  | "len", [ x ] -> Flt (x, "length", [])
  | ("html" | "js" | "urlquery"), [ x ] -> x
  | "printf", S fmt :: vals -> printf_ex line fmt vals
  | "dict", kvs ->
      let rec pairs = function
        | S k :: v :: rest -> (k, v) :: pairs rest
        | [] -> []
        | _ ->
            refuse line "dict takes string keys and values in pairs." "Write dict \"key\" value …"
      in
      M (pairs kvs)
  | "add", [ a; b ] when st.pg.printable -> Bin ("+", a, b)
  | "sub", [ a; b ] when st.pg.printable -> Bin ("-", a, b)
  | "mul", [ a; b ] when st.pg.printable -> Bin ("*", a, b)
  | "mod", [ a; b ] when st.pg.printable -> Bin ("%", a, b)
  | "seq", [ n ] when st.pg.printable -> Fn ("range", [ N "1"; Bin ("+", n, N "1") ], [])
  | "chunk", [ xs; n ] when st.pg.printable -> Flt (xs, "batch", [ n ])
  | "calendar", from :: start :: months when st.pg.printable ->
      Fn ("calendar", [ from ], ("start", start) :: List.map (fun m -> ("months", m)) months)
  | ("bingo" | "wordsearch" | "sudoku" | "maze"), _ when st.pg.printable -> Fn (f, args, [])
  | _ ->
      refuse line
        (Printf.sprintf "%s with %d value%s has no translation." f (List.length args)
           (if List.length args = 1 then "" else "s"))
        "Rewrite the spot with comparisons, index, slice, len or printf \"%s\"."

and printf_ex line fmt vals =
  (* %s %d %v and %%: the parts joined with ~. *)
  let parts = ref [] and lit = Buffer.create 16 and vals = ref vals in
  let flush () =
    if Buffer.length lit > 0 then begin
      parts := S (Buffer.contents lit) :: !parts;
      Buffer.clear lit
    end
  in
  let n = String.length fmt in
  let i = ref 0 in
  while !i < n do
    if fmt.[!i] = '%' && !i + 1 < n then begin
      (match fmt.[!i + 1] with
      | '%' -> Buffer.add_char lit '%'
      | 's' | 'd' | 'v' -> (
          flush ();
          match !vals with
          | v :: rest ->
              parts := v :: !parts;
              vals := rest
          | [] -> refuse line "printf has more verbs than values." "Give each verb its value.")
      | '0' when !i + 3 < n && fmt.[!i + 2] >= '1' && fmt.[!i + 2] <= '9' && fmt.[!i + 3] = 'd' -> (
          (* %02d: zero-padded to a width; a longer number prints whole, as Go printed it. *)
          flush ();
          let w = Char.code fmt.[!i + 2] - Char.code '0' in
          match !vals with
          | v :: rest ->
              let padded =
                Sl (Bin ("~", S (String.make (w - 1) '0'), v), Some (N (string_of_int (-w))), None)
              in
              let short = Bin ("<", Flt (Bin ("~", S "", v), "length", []), N (string_of_int w)) in
              parts := Cond (short, padded, v) :: !parts;
              vals := rest;
              i := !i + 2
          | [] -> refuse line "printf has more verbs than values." "Give each verb its value.")
      | c ->
          refuse line
            (Printf.sprintf "printf's %%%c has no translation." c)
            "Use %s, %d, %v or %0Nd, or format the value in config.");
      i := !i + 2
    end
    else begin
      Buffer.add_char lit fmt.[!i];
      incr i
    end
  done;
  flush ();
  match List.rev !parts with
  | [] -> S ""
  | [ p ] -> p
  | p :: rest -> List.fold_left (fun a b -> Bin ("~", a, b)) p rest

(* A literal printed as Go printed it: as text, its markup characters escaped. *)
let escape s =
  let b = Buffer.create (String.length s) in
  String.iter
    (function
      | '&' -> Buffer.add_string b "&amp;"
      | '<' -> Buffer.add_string b "&lt;"
      | '>' -> Buffer.add_string b "&gt;"
      | '"' -> Buffer.add_string b "&#34;"
      | c -> Buffer.add_char b c)
    s;
  Buffer.contents b

(* and/or outside a condition give an operand, which lfm's templates say with an inline if. *)
let rec value = function
  | Bin ("or", a, b) -> Cond (a, a, value b)
  | Bin ("and", a, b) -> Cond (a, value b, a)
  | e -> e

(* A pipeline printed: printf's parts printed one after another, so numbers need no ~. *)
let printed st env line (p : G.pipeline) =
  match List.rev p.cmds with
  (* Go's count of the concept's parts is lfm's count of the pages' parts. *)
  | [ [ G.Ident "len"; G.Field (base, [ "Parts" ]) ] ]
    when match (base, env.dot, env.root) with
         | None, Print, _ | Some (G.Var ""), _, Print -> true
         | _ -> false ->
      [ T {|<span class="part-count"></span>|} ]
  | (G.Ident "printf" :: G.Str fmt :: args) :: [] ->
      let vals = List.map (arg st env line) args in
      let rec split acc = function Bin ("~", a, b) -> split (b :: acc) a | e -> e :: acc in
      List.map
        (fun e -> match e with S s -> T (escape s) | e -> P e)
        (split [] (printf_ex line fmt vals))
  | _ -> (
      match value (pipe st env line p) with
      | S s -> [ T (escape s) ]
      (* Go prints a boolean as true or false; lfm prints only strings and numbers. *)
      | e when boolean st e -> [ P (Cond (e, S "true", S "false")) ]
      | e -> [ P e ])

(* ── Nodes ── *)

let style_or_script st env (p : G.pipeline) =
  match p.cmds with
  | [ [ G.Ident ("style" as k); G.Str path ] ] | [ [ G.Ident ("script" as k); G.Str path ] ] ->
      (match env.cs with
      | Some cs ->
          if k = "style" then cs.css_c <- cs.css_c @ [ path ] else cs.js_c <- cs.js_c @ [ path ]
      | None -> ());
      ignore st;
      Some (k, path)
  | _ -> None

(* Whether a template's top scope uses its dot whole: printed, passed on (other than to a
   template, which inherits fields), ranged or withed over. *)
let uses_whole_dot nodes =
  let rec in_arg = function
    | G.Dot -> true
    | G.Paren p -> in_pipe p
    | G.Field (Some a, _) -> in_arg a
    | _ -> false
  and in_pipe (p : G.pipeline) = List.exists (List.exists in_arg) p.cmds in
  let rec go = function
    | G.Action (p, _) -> in_pipe p
    | G.If { branches; else_; _ } ->
        List.exists (fun (p, b) -> in_pipe p || List.exists go b) branches
        || Option.fold ~none:false ~some:(List.exists go) else_
    | G.Range { pipe; else_; _ } ->
        in_pipe pipe || Option.fold ~none:false ~some:(List.exists go) else_
    | G.With { branches; else_; _ } ->
        List.exists (fun ((p : G.pipeline), _) -> in_pipe p) branches
        || Option.fold ~none:false ~some:(List.exists go) else_
    | G.Template { arg = Some { cmds = [ [ (G.Dot | G.Var "") ] ]; _ }; _ } -> false
    | G.Template { arg = Some p; _ } -> in_pipe p
    | _ -> false
  in
  List.exists go nodes

let rec nodes st env (ns : G.node list) : nd list =
  let out = ref [] in
  let env = ref env in
  List.iter
    (fun n ->
      try
        match node st !env n with
        | `Nodes l -> out := List.rev_append l !out
        | `Bind (name, v, set) ->
            env := { !env with vars = (name, v) :: !env.vars };
            Option.iter (fun s -> out := s :: !out) set
      with Refused (line, message, fix) ->
        st.findings <- { file = !env.file; line; message; fix } :: st.findings)
    ns;
  List.rev !out

and node st env (n : G.node) =
  match n with
  | G.Text s -> `Nodes [ T s ]
  | G.Comment c -> `Nodes [ Com c ]
  | G.Define _ -> `Nodes []
  | G.Break line | G.Continue line ->
      refuse line "break and continue have no translation." "Filter the list before the loop."
  | G.Action (p, line) -> (
      match style_or_script st env p with
      | Some _ -> `Nodes []
      | None -> (
          match p.decl with
          | [] ->
              `Nodes
                (List.map
                   (function P e -> P (optional ~defined:env.defined st e) | n -> n)
                   (printed st env line p))
          | [ v ] when not p.assign -> (
              let e = value (pipe st env line { p with decl = [] }) in
              match e with
              | V _ ->
                  (* Another name for the item, the page or the edition: the same value. *)
                  `Bind (v, e, None)
              | e ->
                  let name = fresh env v in
                  mark st name e;
                  Hashtbl.replace st.declared name ();
                  `Bind (v, V name, Some (Set (name, e))))
          | [ v ] -> (
              match List.assoc_opt v env.vars with
              | Some (V name) when (not env.in_loop) && Hashtbl.mem st.declared name ->
                  let e = value (pipe st env line { p with decl = [] }) in
                  mark st name e;
                  `Nodes [ Set (name, e) ]
              | _ ->
                  refuse line
                    (Printf.sprintf "$%s is changed inside a loop." v)
                    "Compute the value before the loop, or in config.")
          | _ -> refuse line "Several variables declared at once." "Declare one per action."))
  | G.If { branches; else_; line } ->
      let branches =
        List.map
          (fun ((p : G.pipeline), body) ->
            let c = guard ~component:env.component st (pipe st env line p) in
            (c, nodes st { env with defined = asked c @ env.defined } body))
          branches
      in
      `Nodes [ If (branches, Option.map (nodes st env) else_) ]
  | G.With
      {
        branches =
          [
            ( { decl = []; cmds = [ [ (G.Field ((None | Some (G.Var "")), [ "data" ]) as a) ] ]; _ },
              body );
          ];
        else_ = None;
        _;
      }
    when match a with G.Field (None, _) -> env.dot = Page | _ -> env.root = Page ->
      (* {{with .data}}: the data is the page's top level now, so its body reads the page. *)
      `Nodes (nodes st { env with dot = Page } body)
  | G.With { branches; else_; line } ->
      let sets = ref [] in
      let branches =
        List.map
          (fun ((p : G.pipeline), body) ->
            let e = pipe st env line { p with decl = [] } in
            let e, env' =
              if path_ex e || literal_truth e <> None then (e, env)
              else
                let name = fresh env "value" in
                mark st name e;
                sets := Set (name, e) :: !sets;
                (V name, env)
            in
            let env' =
              match p.decl with [ v ] -> { env' with vars = (v, e) :: env'.vars } | _ -> env'
            in
            let c = guard ~component:env.component st e in
            (c, nodes st { env' with dot = Ex e; defined = asked c @ env'.defined } body))
          branches
      in
      `Nodes (List.rev !sets @ [ If (branches, Option.map (nodes st env) else_) ])
  | G.Range { pipe = p; body; else_; line } ->
      let iter = pipe st env line { p with decl = [] } in
      let shape = static st iter in
      let is_map = match shape with Some (`Assoc _) -> true | _ -> false in
      (match shape with
      | Some (`Assoc l) -> (
          let keys = List.map fst l in
          let rec path = function
            | V "page" -> Some []
            | A (e, f) -> Option.map (fun p -> p @ [ f ]) (path e)
            | _ -> None
          in
          if keys <> List.sort compare keys then
            match path iter with
            | Some (_ :: _ as p) ->
                (* The config is lfm migrate's to write: the map's keys go in Go's order. *)
                if not (List.mem p st.sorted) then st.sorted <- p :: st.sorted
            | _ ->
                refuse line "This range walks a map whose keys are not in order; Go sorts them."
                  "Order the keys in the Go config, or make the map a list.")
      | _ -> ());
      let base =
        match iter with
        | A (_, f) when String.length f > 4 && String.ends_with ~suffix:"ies" f ->
            String.sub f 0 (String.length f - 3) ^ "y"
        | A (_, f) when String.length f > 3 && String.ends_with ~suffix:"s" f ->
            String.sub f 0 (String.length f - 1)
        | _ -> "item"
      in
      let index_var, value_var =
        match p.decl with
        | [] -> (None, fresh env base)
        | [ v ] -> (None, fresh env v)
        | [ i; v ] -> (Some i, fresh env v)
        | _ -> refuse line "A range declares more than two variables." "Declare at most two."
      in
      let vars_go, targets, prelude =
        match (index_var, is_map) with
        | None, false -> ([], [ value_var ], [])
        | None, true -> ([], [ fresh env "key"; value_var ], [])
        | Some i, true ->
            let k = fresh env i in
            ([ (i, V k) ], [ k; value_var ], [])
        | Some i, false ->
            let k = fresh env i in
            ([ (i, V k) ], [ value_var ], [ Set (k, A (V "loop", "index0")) ])
      in
      let vars_go =
        (match p.decl with [ v ] | [ _; v ] -> [ (v, V value_var) ] | _ -> []) @ vars_go
      in
      mark st value_var iter;
      Option.iter (Hashtbl.replace st.elems value_var) (elements st iter);
      (* A variable set at the end of each round to the item ($p = $w) is the previous item when
         read in the next: lfm reads it from the list, list[pos - 1], and the first round from
         the value it had before the loop. *)
      let outer v =
        match List.assoc_opt v env.vars with
        | Some (V n) when Hashtbl.mem st.declared n -> Some n
        | _ -> None
      in
      (* A top-level $v = … that nothing after it in the round reads. *)
      let rec arg_reads v = function
        | G.Var w -> v = w
        | G.Field (Some a, _) -> arg_reads v a
        | G.Paren q -> pipe_reads v q
        | _ -> false
      and pipe_reads v (q : G.pipeline) =
        List.mem v q.decl || List.exists (List.exists (arg_reads v)) q.cmds
      and reads v = function
        | G.Action (q, _) -> pipe_reads v q
        | G.If { branches; else_; _ } | G.With { branches; else_; _ } ->
            List.exists (fun (q, b) -> pipe_reads v q || List.exists (reads v) b) branches
            || Option.fold ~none:false ~some:(List.exists (reads v)) else_
        | G.Range { pipe; body; else_; _ } ->
            pipe_reads v pipe
            || List.exists (reads v) body
            || Option.fold ~none:false ~some:(List.exists (reads v)) else_
        | G.Template { arg = Some q; _ } -> pipe_reads v q
        | _ -> false
      in
      let body, carried =
        if is_map then (body, [])
        else
          let rec go before = function
            | [] -> ([], [])
            | (G.Action (({ assign = true; decl = [ v ]; _ } as q), l) as n) :: rest
              when outer v <> None && not (List.exists (reads v) rest) ->
                let rest', carried = go (n :: before) rest in
                (rest', (v, q, l, List.rev before) :: carried)
            | n :: rest ->
                let rest', carried = go (n :: before) rest in
                (n :: rest', carried)
          in
          go [] body
      in
      let pos, prelude =
        match (carried, index_var, prelude) with
        | [], _, _ -> (None, prelude)
        | _, Some _, Set (k, _) :: _ -> (Some k, prelude)
        | _ ->
            let k = fresh env "position" in
            (Some k, prelude @ [ Set (k, A (V "loop", "index0")) ])
      in
      let item_at at index =
        let vars =
          (match p.decl with [ v ] | [ _; v ] -> [ (v, at) ] | _ -> [])
          @ (match index_var with Some i -> [ (i, index) ] | None -> [])
          @ env.vars
        in
        { env with dot = Ex at; vars }
      in
      let carried_vars, after =
        match pos with
        | None -> ([], [])
        | Some pos ->
            let before = Bin ("-", V pos, N "1") in
            let last = Flt (iter, "last", []) in
            List.fold_left
              (fun (vars, after) (v, (q : G.pipeline), l, before_it) ->
                let n = Option.get (outer v) in
                (* The round's own variables declared before it, for that item too. *)
                let e at index =
                  let env =
                    List.fold_left
                      (fun env node ->
                        match node with
                        | G.Action (({ assign = false; decl = [ x ]; _ } as d), dl) ->
                            let x_e = value (pipe st env dl { d with decl = [] }) in
                            { env with vars = (x, x_e) :: env.vars }
                        | _ -> env)
                      (item_at at index) before_it
                  in
                  value (pipe st env l { q with decl = []; assign = false })
                in
                ( (v, Cond (Bin ("==", V pos, N "0"), V n, e (I (iter, before)) before)) :: vars,
                  after
                  @ [
                      Set (n, Cond (iter, e last (Bin ("-", Flt (iter, "length", []), N "1")), V n));
                    ] ))
              ([], []) carried
      in
      let env' =
        {
          env with
          dot = Ex (V value_var);
          vars = carried_vars @ vars_go @ env.vars;
          in_loop = true;
        }
      in
      let iter = if is_map then Flt (iter, "items", []) else iter in
      `Nodes
        (For (targets, iter, prelude @ nodes st env' body, Option.map (nodes st env) else_) :: after)
  | G.Template { name; arg; line } -> `Nodes (template st env line name arg)

and template st env line name argp =
  let source =
    match Hashtbl.find_opt st.defines name with
    | Some (file, body) -> Some (file, body)
    | None -> (
        match st.pg.partial name with
        | Some (file, src) -> (
            match G.parse src with
            | Ok ns ->
                collect_defines st file ns;
                Some (file, ns)
            | Error (l, m) ->
                refuse line
                  (Printf.sprintf "The partial %s does not parse (line %d: %s)." name l m)
                  "Fix the partial.")
        | None -> None)
  in
  match source with
  | None ->
      refuse line
        (Printf.sprintf "The template %s is neither a partial nor defined." name)
        "Create the partial or remove the call."
  | Some (file, body) ->
      if List.mem name st.stack then
        refuse line
          (Printf.sprintf "%s calls itself (%s)." name
             (String.concat " → " (List.rev (name :: st.stack))))
          "Break the cycle.";
      (* (dict …) and (.) say what dict … and . say. *)
      let rec bare (p : G.pipeline) =
        match p with { cmds = [ [ G.Paren inner ] ]; decl = []; _ } -> bare inner | p -> p
      in
      let argp = Option.map bare argp in
      let d : dotv =
        match argp with
        | None -> Ex Null
        | Some { cmds = [ [ G.Dot ] ]; decl = []; _ } -> env.dot
        | Some { cmds = [ [ G.Var "" ] ]; decl = []; _ } -> env.root
        | Some { cmds = [ G.Ident "dict" :: kvs ]; decl = []; _ } ->
            (* The dot and the root stay what they are, so their fields keep folding. *)
            let value = function
              | G.Dot -> env.dot
              | G.Var "" -> env.root
              | a -> Ex (arg st env line a)
            in
            let rec pairs = function
              | G.Str k :: v :: rest -> (k, value v) :: pairs rest
              | [] -> []
              | _ ->
                  refuse line "dict takes string keys and values in pairs."
                    "Write dict \"key\" value …"
            in
            Dict (pairs kvs)
        | Some p -> Ex (pipe st env line p)
      in
      let cname = component_name name in
      st.stack <- name :: st.stack;
      let result =
        if st.inline cname then
          (* In place: the partial's dot is what the call passed; its variables start afresh. *)
          nodes st { env with dot = d; root = d; vars = []; file; cs = env.cs } body
        else component_call st env line name cname file body d
      in
      st.stack <- List.tl st.stack;
      result

and collect_defines st file ns =
  List.iter
    (function
      | G.Define { name; body; _ } ->
          if not (Hashtbl.mem st.defines name) then Hashtbl.replace st.defines name (file, body)
      | _ -> ())
    ns

and component_call st env line name cname file body d =
  let kind =
    match d with
    | Page -> "page"
    | Print -> "print"
    | Inputs { fold; _ } -> if fold then "page" else "root"
    | Page_as _ -> "page"
    | Ex _ -> "value"
    | Dict kvs ->
        "dict:"
        ^ String.concat ","
            (List.sort compare
               (List.map
                  (fun (k, dv) -> match dv with Page | Page_as _ -> k ^ "=page" | _ -> k)
                  kvs))
  in
  let call_name, inputs, whole_mode =
    match Hashtbl.find_opt st.memo (name ^ "\000" ^ kind) with
    | Some r -> r
    | None ->
        let call_name =
          let rec pick k =
            let n = if k = 1 then cname else cname ^ "_" ^ string_of_int k in
            if Hashtbl.mem st.used_names n then pick (k + 1) else n
          in
          pick 1
        in
        Hashtbl.replace st.used_names call_name ();
        let whole_mode = uses_whole_dot body in
        let cs = { inputs = []; css_c = []; js_c = [] } in
        let root : dotv =
          if whole_mode then begin
            cs.inputs <- [ "item" ];
            Ex (V "item")
          end
          else
            Inputs
              {
                fold =
                  (match d with
                  | Page | Page_as _ -> true
                  | Inputs { fold; _ } -> fold
                  | _ -> false);
                pages =
                  (match d with
                  | Dict kvs ->
                      List.filter_map
                        (fun (k, dv) -> match dv with Page | Page_as _ -> Some k | _ -> None)
                        kvs
                  | _ -> []);
              }
        in
        let names = Hashtbl.create 16 in
        List.iter (fun n -> Hashtbl.replace names n ()) [ "item" ];
        let cenv =
          {
            dot = root;
            root;
            vars = [];
            file;
            cs = Some cs;
            component = true;
            names;
            in_loop = false;
            defined = [];
          }
        in
        (* Inputs are found while translating; the locals avoid every field name it reads. *)
        let rec reserve = function
          | G.Field (None, f :: _) -> Hashtbl.replace names f ()
          | G.Field (Some a, _) | G.Paren { cmds = [ [ a ] ]; _ } -> reserve a
          | G.Paren p -> List.iter (List.iter reserve) p.cmds
          | _ -> ()
        in
        let rec scan = function
          | G.Action (p, _) -> List.iter (List.iter reserve) p.cmds
          | G.If { branches; else_; _ } | G.With { branches; else_; _ } ->
              List.iter
                (fun ((p : G.pipeline), b) ->
                  List.iter (List.iter reserve) p.cmds;
                  List.iter scan b)
                branches;
              Option.iter (List.iter scan) else_
          | G.Range { pipe; body; else_; _ } ->
              List.iter (List.iter reserve) pipe.cmds;
              List.iter scan body;
              Option.iter (List.iter scan) else_
          | G.Template { arg = Some p; _ } -> List.iter (List.iter reserve) p.cmds
          | _ -> ()
        in
        List.iter scan body;
        let translated, problems =
          in_place
            (joined
               (operands
                  (folded (renamed ~details:st.pg.offer_details st.pg.renames (nodes st cenv body)))))
        in
        List.iter
          (fun message ->
            st.findings <-
              {
                file;
                line;
                message;
                fix =
                  "Put the whole value in the page data and print it there, or make the loop build \
                   whole elements.";
              }
              :: st.findings)
          problems;
        let html = print_nodes translated in
        (match Lfm_tmpl.Parser.parse ~file:(call_name ^ ".html") html with
        | Ok _ -> ()
        | Error d ->
            st.findings <-
              {
                file;
                line;
                message = "lfm migrate wrote a component lfm cannot read: " ^ d.message;
                fix = "Report this partial to lfm.";
              }
              :: st.findings);
        st.comps <-
          { name = call_name; html; css = cs.css_c; js = cs.js_c; from = file } :: st.comps;
        let r = (call_name, cs.inputs, whole_mode) in
        Hashtbl.replace st.memo (name ^ "\000" ^ kind) r;
        r
  in
  let args =
    if whole_mode then [ ("item", whole st env line d) ]
    else
      List.map
        (fun n ->
          if String.starts_with ~prefix:"urls." n then
            let k = String.sub n 5 (String.length n - 5) in
            (url_var k, url_read st env line k [])
          else
            let e = resolve st env line d [ n ] in
            (* A field this page does not have: Go's partial read it as empty. *)
            let e =
              match values st e with
              | Some vs when List.for_all Option.is_none vs ->
                  if not (List.mem call_name st.lacking) then st.lacking <- call_name :: st.lacking;
                  Null
              | _ -> e
            in
            (input_var n, e))
        inputs
  in
  [ P (Call (call_name, args)) ]

let calls src =
  match G.parse src with
  | Error _ -> []
  | Ok ns ->
      let acc = ref [] in
      let rec go = function
        | G.Template { name; _ } -> if not (List.mem name !acc) then acc := name :: !acc
        | G.If { branches; else_; _ } | G.With { branches; else_; _ } ->
            List.iter (fun (_, b) -> List.iter go b) branches;
            Option.iter (List.iter go) else_
        | G.Range { body; else_; _ } ->
            List.iter go body;
            Option.iter (List.iter go) else_
        | G.Define { body; _ } -> List.iter go body
        | _ -> ()
      in
      List.iter go ns;
      List.rev !acc

(* Go appended the selected config as JSON at the end of the body, its paths' structure kept. *)
let browser_data (pg : page) =
  match pg.browser_data with
  | [] -> None
  | paths ->
      let leaf full =
        match full with
        | [ "urls"; k ] -> S (Option.value ~default:"" (List.assoc_opt k pg.urls))
        | "data" :: k :: rest -> List.fold_left (fun e f -> A (e, f)) (A (V "page", k)) rest
        | fs -> List.fold_left (fun e f -> A (e, f)) (V "page") fs
      in
      let rec add tree parts full =
        match parts with
        | [] -> tree
        | [ last ] -> List.filter (fun (k, _) -> k <> last) tree @ [ (last, `Leaf (leaf full)) ]
        | p :: rest ->
            let sub = match List.assoc_opt p tree with Some (`Node t) -> t | _ -> [] in
            List.filter (fun (k, _) -> k <> p) tree @ [ (p, `Node (add sub rest full)) ]
      in
      let tree =
        List.fold_left
          (fun t path ->
            let parts = String.split_on_char '.' path in
            add t parts parts)
          [] paths
      in
      let rec to_ex t =
        M (List.map (fun (k, v) -> (k, match v with `Leaf e -> e | `Node t -> to_ex t)) t)
      in
      Some
        ("<script type=\"application/json\" id=\"product-data\">{{ "
        ^ ex_str (renamed_ex ~details:pg.offer_details pg.renames (to_ex tree))
        ^ " }}</script>")

let page ~inline (pg : page) =
  let st =
    {
      pg;
      findings = [];
      comps = [];
      sorted = [];
      lacking = [];
      elems = Hashtbl.create 16;
      declared = Hashtbl.create 16;
      memo = Hashtbl.create 16;
      used_names = Hashtbl.create 16;
      defines = Hashtbl.create 16;
      stack = [];
      (* A printable's dialect holds in its own file only: its partials are written in place. *)
      inline = (if pg.printable then fun _ -> true else inline);
      generated = Hashtbl.create 8;
    }
  in
  match G.parse pg.source with
  | Error (line, m) ->
      {
        html = "";
        css = [];
        js = [];
        components = [];
        findings =
          [
            {
              file = pg.file;
              line;
              message = "The Go template does not parse: " ^ m;
              fix = "Fix it with Go lfm first.";
            };
          ];
        sorted = [];
        lacking = [];
      }
  | Ok ns ->
      List.iter
        (fun (file, src) ->
          match G.parse src with Ok ns -> collect_defines st file ns | Error _ -> ())
        pg.templates;
      collect_defines st pg.file ns;
      (* Locals never shadow a component: every name a template of the project calls is taken. *)
      let taken = Hashtbl.create 32 in
      let rec reach name =
        if not (Hashtbl.mem taken name) then begin
          Hashtbl.replace taken name ();
          match pg.partial name with Some (_, src) -> List.iter reach (calls src) | None -> ()
        end
      in
      List.iter reach (calls pg.source);
      List.iter (fun (_, src) -> List.iter reach (calls src)) pg.templates;
      Hashtbl.iter (fun name _ -> Hashtbl.replace taken name ()) st.defines;
      let cs = { inputs = []; css_c = []; js_c = [] } in
      let root = if pg.printable then Print else Page in
      let env =
        {
          dot = root;
          root;
          vars = [];
          file = pg.file;
          cs = None;
          component = false;
          names =
            (let t = Hashtbl.create 16 in
             Hashtbl.iter (fun name () -> Hashtbl.replace t (component_name name) ()) taken;
             t);
          in_loop = false;
          defined = [];
        }
      in
      (* The page's own helpers are collected through a state of its own. *)
      let env = { env with cs = Some cs } in
      let translated, problems =
        in_place
          (joined
             (operands
                (folded (renamed ~details:st.pg.offer_details st.pg.renames (nodes st env ns)))))
      in
      List.iter
        (fun message ->
          st.findings <-
            {
              file = pg.file;
              line = 0;
              message;
              fix =
                "Put the whole value in the page data and print it there, or make the loop build \
                 whole elements.";
            }
            :: st.findings)
        problems;
      let html = print_nodes translated in
      let html =
        match browser_data pg with
        | None -> html
        | Some tag -> (
            let rec last from acc =
              match Lfm_base.Text.find ~from html "</body>" with
              | Some k -> last (k + 1) (Some k)
              | None -> acc
            in
            match last 0 None with
            | Some k -> String.sub html 0 k ^ tag ^ String.sub html k (String.length html - k)
            | None -> html ^ tag)
      in
      let file = if pg.printable then "printable.html" else "page.html" in
      (match Lfm_tmpl.Parser.parse ~file html with
      | Ok _ -> ()
      | Error d ->
          st.findings <-
            {
              file = pg.file;
              line = 1;
              message = "lfm migrate wrote a template lfm cannot read: " ^ d.message;
              fix = "Report this template to lfm.";
            }
            :: st.findings);
      {
        html;
        css = cs.css_c;
        js = cs.js_c;
        components = List.rev st.comps;
        findings = List.rev st.findings;
        sorted = List.rev st.sorted;
        lacking = st.lacking;
      }

(* ── Tests ── *)

let%fixture run ?(inline = fun _ -> false) ?(partials = []) ?(urls = []) ?(data = `Assoc [])
    ?(printable = false) ?(variants = []) src =
  page ~inline
    {
      file = "index.html.tmpl";
      source = src;
      partial = (fun n -> Option.map (fun s -> (n, s)) (List.assoc_opt n partials));
      templates = [];
      data;
      urls;
      browser_data = [];
      renames = [];
      offer_details = [];
      printable;
      variants;
    }

let%test "fields, data and urls fold as the config moves them; literals are text" =
  let o =
    run
      ~urls:[ ("anfrage", "/#anfrage?a=1&b=2") ]
      {|<h1>{{.title}}</h1><p>{{.data.lead}}</p><a href="{{.urls.anfrage}}">x</a>|}
  in
  o.findings = []
  && o.html
     = {|<h1>{{ page.title }}</h1><p>{{ page.lead }}</p><a href="/#anfrage?a=1&amp;b=2">x</a>|}

let%test "range, with, index, eq and printf say the same in Jinja" =
  let o =
    run
      ~data:(`Assoc [ ("plan", `Assoc [ ("min", `Int 1) ]) ])
      {|{{range $i, $v := .data.faq}}{{if eq $i 0}}first{{end}}{{$v.q}}{{end}}{{with .data.plan}}{{.min}}{{end}}{{index .data.xs 1}}{{printf "%d of %s" .data.n .title}}|}
  in
  o.findings = []
  && o.html
     = {|{% for v in page.faq %}{% set i = loop.index0 %}{% if i == 0 %}first{% endif %}{{ v.q }}{% endfor %}{% if page.plan %}{{ page.plan.min }}{% endif %}{{ page.xs[1] }}{{ page.n }} of {{ page.title }}|}

let%test
    "a partial called with the dot is a component of the fields it reads; with dict, of its keys" =
  let o =
    run
      ~partials:
        [
          ("partials/site/footer.html.tmpl", {|<footer>{{.title}} {{.data.year}}</footer>|});
          ("partials/card.html.tmpl", {|<a href="{{.root.urls.shop}}">{{.c.name}}</a>|});
        ]
      ~urls:[ ("shop", "/shop/") ]
      ~data:
        (`Assoc
           [
             ("title", `String "T");
             ("year", `Int 2026);
             ("cards", `List [ `Assoc [ ("name", `String "c") ] ]);
           ])
      {|{{template "partials/site/footer.html.tmpl" .}}{{range .data.cards}}{{template "partials/card.html.tmpl" (dict "root" $ "c" .)}}{{end}}|}
  in
  o.findings = []
  && o.html
     = {|{{ site_footer(title=page.title, year=page.year) }}{% for card2 in page.cards %}{{ card(shop_url="/shop/", c=card2) }}{% endfor %}|}
  && List.map (fun (c : component) -> (c.name, c.html)) o.components
     = [
         ("site_footer", {|<footer>{{ title }} {{ year }}</footer>|});
         ("card", {|<a href="{{ shop_url }}">{{ c.name }}</a>|});
       ]

let%test "inlined partials take the call's dot; style and script become imports" =
  let o =
    run
      ~inline:(fun _ -> true)
      ~partials:[ ("partials/x.html.tmpl", {|{{style "assets/x.css"}}<b>{{.name}}</b>|}) ]
      {|{{style "assets/main.css"}}{{script "assets/main.js"}}{{range .data.items}}{{template "partials/x.html.tmpl" .}}{{end}}|}
  in
  o.findings = []
  && o.html = {|{% for item in page.items %}<b>{{ item.name }}</b>{% endfor %}|}
  && o.css = [ "assets/main.css"; "assets/x.css" ]
  && o.js = [ "assets/main.js" ]

let%test "what has no translation is named at its line" =
  let o = run "a\n{{range .data.xs}}{{$n = 1}}{{end}}\n{{printf \"%x\" .data.n}}" in
  List.map (fun (f : finding) -> f.line) o.findings = [ 2; 3 ]

let%test "printables: the edition's axes by name, generators and arithmetic" =
  let o =
    run ~printable:true
      ~variants:[ ("ink", [ "color"; "ink-saver" ]) ]
      {|{{if .Edition.Is "ink-saver"}}i{{end}}{{.Version}}{{range seq 3}}{{mul . 2}}{{end}}{{range chunk .Data.days 7}}w{{end}}|}
  in
  o.findings = []
  && o.html
     = {|{% if edition.ink == "ink-saver" %}i{% endif %}{{ printable.version }}{% for item in range(1, 3 + 1) %}{{ item * 2 }}{% endfor %}{% for item2 in data.days | batch(7) %}w{% endfor %}|}

let%test "printables: a generator's fields are Go's, the data's keys stay as written" =
  let o =
    run ~printable:true
      ~data:(`Assoc [ ("final", `Assoc [ ("de", `Assoc [ ("T01", `String "x") ]) ]) ])
      {|{{with .Data.final.de}}{{.T01}}{{end}}{{range (calendar "2027-01" "monday" 1).Months}}{{.Name}}{{end}}|}
  in
  o.findings = []
  && o.html
     = {|{% if data.final.de %}{{ data.final.de.T01 }}{% endif %}{% for month in calendar("2027-01", start="monday", months=1).months %}{{ month.name }}{% endfor %}|}

let%test "printables: Go slices a known text by bytes, lfm by characters" =
  let data = `Assoc [ ("t", `String "38,5 °C oder") ] in
  let o =
    run ~printable:true ~data {|{{slice .Data.t 0 8}}|{{slice .Data.t 8}}|{{slice .Data.t 0 2}}|}
  in
  o.findings = []
  && o.html = {|{{ data.t[0:7] }}|{{ data.t[7:] }}|{{ data.t[0:2] }}|}
  && List.map
       (fun (f : finding) -> f.line)
       (run ~printable:true ~data {|{{slice .Data.t 6}}|}).findings
     = [ 1 ]

let%test "printables: the count of parts and the seller have counterparts; the plan does not" =
  let o = run ~printable:true {|{{len .Parts}} {{.Shop}} {{len $.Parts}}|} in
  o.findings = []
  && o.html
     = {|<span class="part-count"></span> {{ printable.seller }} <span class="part-count"></span>|}
  && List.length (run ~printable:true "{{range .Parts}}{{.Name}}{{end}}{{.Promise}}").findings = 2

let%test "an external url prints from the config; one on the site is its path" =
  let o =
    run
      ~urls:[ ("shop", "https://shop.example/"); ("home", "/") ]
      {|<a href="{{.urls.shop}}">a</a><a href="{{.urls.home}}">b</a>|}
  in
  o.html = {|<a href="{{ page.externalLinks.shop }}">a</a><a href="/">b</a>|}

let%test "an if inside an attribute's value is an inline value; outside a tag it stays a block" =
  let o =
    run
      ~data:(`Assoc [ ("on", `Bool true) ])
      {|<a class="x {{if .data.on}}y{{else}}z{{end}}">{{if .data.on}}<b>k</b>{{end}}</a>|}
  in
  o.findings = []
  && o.html = {|<a class="x {{ "y" if page.on else "z" }}">{% if page.on %}<b>k</b>{% endif %}</a>|}

let%test "a range inside a tag is named; a loop's <option>s are closed as HTML closes them" =
  let bad = run {|<i data-x="{{range .data.l}}{{.}}{{end}}"></i>|} in
  let ok = run {|<select>{{range .data.l}}<option>{{.}}{{end}}</select>|} in
  List.map (fun f -> f.message) bad.findings
  = [ "A range inside data-x= of <i>: lfm's loops make elements, not parts of a tag." ]
  && ok.html = {|<select>{% for item in page.l %}<option>{{ item }}</option>{% endfor %}</select>|}

let%test "literal dicts and conditions fold; a missing key is Go's zero" =
  let o =
    run
      ~partials:
        [ ("head", {|{{if index . "month"}}M{{end}}<h1>{{.title}}</h1>{{if .c}}{{.c.we}}{{end}}|}) ]
      ~inline:(fun _ -> true)
      {|{{template "head" (dict "title" "T" "c" "")}}|}
  in
  o.findings = [] && o.html = "<h1>T</h1>"

let%test "a field some loop items lack is asked for; a boolean prints as Go printed it" =
  let o =
    run
      ~data:
        (`Assoc
           [
             ( "l",
               `List
                 [ `Assoc [ ("a", `String "x"); ("b", `Bool true) ]; `Assoc [ ("b", `Bool false) ] ]
             );
           ])
      {|{{range .data.l}}{{if .a}}{{.a}}{{end}}<i data-b="{{.b}}"></i>{{end}}|}
  in
  o.findings = []
  && o.html
     = {|{% for item in page.l %}{% if (item.a is defined) and item.a %}{{ item.a }}{% endif %}<i data-b="{{ "true" if item.b else "false" }}"></i>{% endfor %}|}

let%test "a variable carried to the next round is the previous item; %02d pads as Go did" =
  let o =
    run
      ~data:(`Assoc [ ("ws", `List [ `Int 10; `Int 30 ]) ])
      {|{{$p := 0}}{{range $i, $w := .data.ws}}<i data-p="{{$p}}" data-n="{{printf "%02d" $i}}"></i>{{$p = $w}}{{end}}{{$p}}|}
  in
  o.findings = []
  && o.html
     = {|{% set p = 0 %}{% for w in page.ws %}{% set i = loop.index0 %}<i data-p="{{ p if (i == 0) else page.ws[i - 1] }}" data-n="{{ ("0" ~ i)[-2:] if (("" ~ i) | length < 2) else i }}"></i>{% endfor %}{% set p = page.ws | last if page.ws else p %}{{ p }}|}

let%test "an element chosen by a condition and closed by it is one block; or and and as values" =
  let o =
    run
      ~data:(`Assoc [ ("cur", `String "a"); ("k", `String "x") ])
      {|{{if eq .data.cur "a"}}<span>{{else}}<a href="/a">{{end}}<b>A</b>{{if eq .data.cur "a"}}</span>{{else}}</a>{{end}}{{if eq (or .data.k "") "x"}}y{{end}}|}
  in
  o.findings = []
  && o.html
     = {|{% if page.cur == "a" %}<span><b>A</b></span>{% else %}<a href="/a"><b>A</b></a>{% endif %}{% if (page.k if page.k else "") == "x" %}y{% endif %}|}
