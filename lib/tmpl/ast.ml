(** The Jinja subset's syntax tree (section 5). Every node carries its location, so the formatter,
    the checker and every finding point at the exact source. *)

type loc = { line : int; column : int }

(* A template problem found while lexing, parsing or structuring: where, what is wrong, the fix.
   Each pass turns it into a finding of its own rule at its boundary. *)
exception Problem of loc * string * string

type binop = Eq | Ne | Lt | Le | Gt | Ge | In | Not_in | Concat | Add | Sub | Mul | Mod | And | Or

(* The fifteen filters and three tests (5.2): names resolved once by the parser, so the checker and
   the renderer match on constructors and the compiler keeps the three in agreement. *)
type filter =
  | Lower
  | Upper
  | Trim
  | Replace
  | Length
  | First
  | Last
  | Join
  | Reverse
  | Sort
  | Selectattr
  | Rejectattr
  | Map_attr
  | Items
  | Tojson

type test = Is_defined | Is_none | Is_eq

let filter_name = function
  | Lower -> "lower"
  | Upper -> "upper"
  | Trim -> "trim"
  | Replace -> "replace"
  | Length -> "length"
  | First -> "first"
  | Last -> "last"
  | Join -> "join"
  | Reverse -> "reverse"
  | Sort -> "sort"
  | Selectattr -> "selectattr"
  | Rejectattr -> "rejectattr"
  | Map_attr -> "map"
  | Items -> "items"
  | Tojson -> "tojson"

let test_name = function Is_defined -> "defined" | Is_none -> "none" | Is_eq -> "eq"

let filters =
  List.map
    (fun f -> (filter_name f, f))
    [
      Lower;
      Upper;
      Trim;
      Replace;
      Length;
      First;
      Last;
      Join;
      Reverse;
      Sort;
      Selectattr;
      Rejectattr;
      Map_attr;
      Items;
      Tojson;
    ]

(* What each filter takes: the checker validates every call against it, so the renderer never sees an
   argument it would ignore. *)
type signature = {
  positional : int * int;  (** How many, at least and at most. *)
  keywords : string list;  (** The keyword arguments it understands. *)
  required : string list;  (** Those of [keywords] it cannot do without. *)
  usage : string;  (** For the fix: [replace("old", "new")]. *)
}

let signature f =
  let s ?(positional = (0, 0)) ?(keywords = []) ?(required = []) usage =
    { positional; keywords; required; usage }
  in
  match f with
  | Lower -> s "lower"
  | Upper -> s "upper"
  | Trim -> s "trim"
  | Length -> s "length"
  | First -> s "first"
  | Last -> s "last"
  | Reverse -> s "reverse"
  | Items -> s "items"
  | Tojson -> s "tojson"
  | Replace -> s ~positional:(2, 2) {|replace("old", "new")|}
  | Join -> s ~positional:(0, 1) {|join(", ")|}
  | Sort ->
      s
        ~keywords:[ "attribute"; "reverse"; "case_sensitive" ]
        {|sort, or sort(attribute="date", reverse=true, case_sensitive=true)|}
  | Selectattr ->
      s ~positional:(1, 3)
        {|selectattr("draft"), selectattr("tag", "eq", "go") or selectattr("tag", "defined")|}
  | Rejectattr ->
      s ~positional:(1, 3)
        {|rejectattr("draft"), rejectattr("tag", "eq", "go") or rejectattr("tag", "none")|}
  | Map_attr -> s ~keywords:[ "attribute" ] ~required:[ "attribute" ] {|map(attribute="name")|}

(* The first way a call breaks its filter's signature, as (message, fix). *)
let signature_problem f ~positional ~keywords =
  let g = signature f and name = filter_name f in
  let lo, hi = g.positional in
  let fix = "Write " ^ g.usage ^ "." in
  let rec dup = function [] -> None | k :: r -> if List.mem k r then Some k else dup r in
  if positional < lo || positional > hi then
    Some
      ( (match (lo, hi) with
        | 0, 0 -> Printf.sprintf "%s takes no positional arguments." name
        | l, h when l = h ->
            Printf.sprintf "%s takes %d positional arguments, not %d." name l positional
        | l, h ->
            Printf.sprintf "%s takes %d to %d positional arguments, not %d." name l h positional),
        fix )
  else
    match List.find_opt (fun k -> not (List.mem k g.keywords)) keywords with
    | Some k -> Some (Printf.sprintf "%s has no argument %s." name k, fix)
    | None -> (
        match dup keywords with
        | Some k -> Some (Printf.sprintf "%s is given twice." k, fix)
        | None -> (
            match List.find_opt (fun k -> not (List.mem k keywords)) g.required with
            | Some k -> Some (Printf.sprintf "%s needs %s=…." name k, fix)
            | None -> None))

let tests = List.map (fun t -> (test_name t, t)) [ Is_defined; Is_none; Is_eq ]

type expr = { e : expr_desc; loc : loc }

and expr_desc =
  | Str of string
  | Int of int
  | Float of float
  | Bool of bool
  | None_
  | List of expr list
  | Map of (string * expr) list
  | Var of string
  | Attr of expr * string  (** [a.b] *)
  | Index of expr * expr  (** [a["k"]], [a[0]] *)
  | Slice of expr * expr option * expr option  (** [a[:3]] *)
  | Not of expr
  | Neg of expr
  | Binop of binop * expr * expr
  | Cond of { cond : expr; then_ : expr; else_ : expr }  (** [a if c else b] *)
  | Filter of { arg : expr; name : filter; args : expr list; kwargs : (string * expr) list }
  | Test of { arg : expr; name : test; negated : bool; args : expr list }
  | Call of { name : string; kwargs : (string * expr) list }
      (** A component call, named arguments only. *)
  | Caller  (** [caller()] inside a component. *)

type node =
  | Text of string * loc
  | Print of expr
  | If of { branches : (expr * node list) list; else_ : node list option; loc : loc }
  | For of {
      targets : string list;
      iter : expr;
      body : node list;
      empty : node list option;
      loc : loc;
    }
  | Set of { name : string; value : expr; loc : loc }
  | Call_block of { name : string; kwargs : (string * expr) list; body : node list; loc : loc }

type template = { file : string; nodes : node list }

(* The expressions directly inside one: every walk over expressions is built on this one match. *)
let children (e : expr) =
  match e.e with
  | Str _ | Int _ | Float _ | Bool _ | None_ | Var _ | Caller -> []
  | Attr (a, _) | Not a | Neg a -> [ a ]
  | Index (a, b) | Binop (_, a, b) -> [ a; b ]
  | Slice (a, x, y) -> a :: (Option.to_list x @ Option.to_list y)
  | List l -> l
  | Map l -> List.map snd l
  | Cond { cond; then_; else_ } -> [ cond; then_; else_ ]
  | Filter { arg; args; kwargs; _ } -> (arg :: args) @ List.map snd kwargs
  | Test { arg; args; _ } -> arg :: args
  | Call { kwargs; _ } -> List.map snd kwargs

(* The location of byte offsets in [s], which starts at [base]: a cursor that walks forward, so
   locating every token of a tag scans it once. *)
let locator (base : loc) s =
  let off = ref 0 and line = ref base.line and col = ref base.column in
  fun i ->
    if i < !off then (
      off := 0;
      line := base.line;
      col := base.column);
    while !off < i do
      if s.[!off] = '\n' then (
        incr line;
        col := 1)
      else if Lfm_base.Utf8.begins s.[!off] then incr col;
      incr off
    done;
    { line = !line; column = !col }

(* The access path an expression names, if it names one: page.hero.src, page.tags[0]. A string index
   reads as a field (page.hero["src"] is page.hero.src), so a guard on one covers the other. *)
let path_text e =
  (* Segments collected outside in and joined once: a long chain costs its length, not its square. *)
  let rec go acc e =
    match e.e with
    | Var x -> Some (x :: acc)
    | Attr (a, f) | Index (a, { e = Str f; _ }) -> go ("." :: f :: acc) a
    | Index (a, { e = Int i; _ }) -> go ("[" :: string_of_int i :: "]" :: acc) a
    | _ -> None
  in
  Option.map (String.concat "") (go [] e)

(* Whether [f] holds for the expression or any expression inside it. *)
let rec exists f e = f e || List.exists (exists f) (children e)

(* [f] on the expression and every expression inside it, outside in. *)
let rec iter f e =
  f e;
  List.iter (iter f) (children e)
