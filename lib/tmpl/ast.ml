type loc = { line : int; column : int }

exception Problem of loc * string * string

type binop = Eq | Ne | Lt | Le | Gt | Ge | In | Not_in | Concat | Add | Sub | Mul | Mod | And | Or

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
  | Attr of expr * string
  | Index of expr * expr
  | Slice of expr * expr option * expr option
  | Not of expr
  | Neg of expr
  | Binop of binop * expr * expr
  | Cond of { cond : expr; then_ : expr; else_ : expr }
  | Filter of { arg : expr; filter : filter }
  | Test of { arg : expr; test : test; negated : bool }
  | Call of { name : string; kwargs : (string * expr) list }
  | Fn of { name : string; args : expr list; kwargs : (string * expr) list }
  | Caller

and filter =
  | Lower
  | Upper
  | Trim
  | Length
  | First
  | Last
  | Reverse
  | Items
  | Tojson
  | Replace of expr * expr
  | Join of expr option
  | Sort of { attribute : expr option; reverse : expr option; case_sensitive : expr option }
  | Select of { reject : bool; field : expr; test : select_test }
  | Map_attr of expr
  | Batch of expr

and select_test = Truthy | Defined | Null | Equals of expr
and test = Is_defined | Is_none | Is_eq of expr

let filter_names =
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

let printable_filters = [ "batch" ]

let filter_name = function
  | Lower -> "lower"
  | Upper -> "upper"
  | Trim -> "trim"
  | Replace _ -> "replace"
  | Length -> "length"
  | First -> "first"
  | Last -> "last"
  | Join _ -> "join"
  | Reverse -> "reverse"
  | Sort _ -> "sort"
  | Select { reject = false; _ } -> "selectattr"
  | Select { reject = true; _ } -> "rejectattr"
  | Map_attr _ -> "map"
  | Items -> "items"
  | Tojson -> "tojson"
  | Batch _ -> "batch"

let filter_usage = function
  | "replace" -> {|replace("old", "new")|}
  | "join" -> {|join(", ")|}
  | "sort" -> {|sort, or sort(attribute="date", reverse=true, case_sensitive=true)|}
  | "selectattr" ->
      {|selectattr("draft"), selectattr("tag", "eq", "go") or selectattr("tag", "defined")|}
  | "rejectattr" ->
      {|rejectattr("draft"), rejectattr("tag", "eq", "go") or rejectattr("tag", "none")|}
  | "map" -> {|map(attribute="name")|}
  | "batch" -> "batch(3)"
  | name -> name

let test_name = function Is_defined -> "defined" | Is_none -> "none" | Is_eq _ -> "eq"

type targets = One of string | Pair of string * string

type node =
  | Text of string * loc
  | Verbatim of string * loc  (** A {% raw %} block: in HTML, its bytes ship as written. *)
  | Print of expr
  | If of { branches : (expr * node list) list; else_ : node list option; loc : loc }
  | For of { targets : targets; iter : expr; body : node list; empty : node list option; loc : loc }
  | Set of { name : string; value : expr; loc : loc }
  | Call_block of { name : string; kwargs : (string * expr) list; body : node list; loc : loc }

type template = { file : string; nodes : node list }

let target_names = function One x -> [ x ] | Pair (k, v) -> [ k; v ]

(* Every walk over expressions is built on this match, or on [map_children], its twin that
   rebuilds. *)
let children (e : expr) =
  match e.e with
  | Str _ | Int _ | Float _ | Bool _ | None_ | Var _ | Caller -> []
  | Attr (a, _) | Not a | Neg a -> [ a ]
  | Index (a, b) | Binop (_, a, b) -> [ a; b ]
  | Slice (a, x, y) -> a :: (Option.to_list x @ Option.to_list y)
  | List l -> l
  | Map l -> List.map snd l
  | Cond { cond; then_; else_ } -> [ cond; then_; else_ ]
  | Filter { arg; filter } -> (
      match filter with
      | Lower | Upper | Trim | Length | First | Last | Reverse | Items | Tojson -> [ arg ]
      | Replace (a, b) -> [ arg; a; b ]
      | Join x -> arg :: Option.to_list x
      | Map_attr x | Batch x -> [ arg; x ]
      | Sort { attribute; reverse; case_sensitive } ->
          arg :: (Option.to_list attribute @ Option.to_list reverse @ Option.to_list case_sensitive)
      | Select { field; test = Equals v; _ } -> [ arg; field; v ]
      | Select { field; test = Truthy | Defined | Null; _ } -> [ arg; field ])
  | Test { arg; test = Is_eq v; _ } -> [ arg; v ]
  | Test { arg; test = Is_defined | Is_none; _ } -> [ arg ]
  | Call { kwargs; _ } -> List.map snd kwargs
  | Fn { args; kwargs; _ } -> args @ List.map snd kwargs

let map_children f (e : expr) =
  let opt = Option.map f and kw = List.map (fun (k, v) -> (k, f v)) in
  let filter = function
    | (Lower | Upper | Trim | Length | First | Last | Reverse | Items | Tojson) as x -> x
    | Replace (a, b) -> Replace (f a, f b)
    | Join x -> Join (opt x)
    | Map_attr x -> Map_attr (f x)
    | Batch x -> Batch (f x)
    | Sort { attribute; reverse; case_sensitive } ->
        Sort
          { attribute = opt attribute; reverse = opt reverse; case_sensitive = opt case_sensitive }
    | Select s ->
        Select
          {
            s with
            field = f s.field;
            test = (match s.test with Equals v -> Equals (f v) | t -> t);
          }
  in
  let d =
    match e.e with
    | (Str _ | Int _ | Float _ | Bool _ | None_ | Var _ | Caller) as x -> x
    | List l -> List (List.map f l)
    | Map l -> Map (kw l)
    | Attr (a, x) -> Attr (f a, x)
    | Index (a, i) -> Index (f a, f i)
    | Slice (a, x, y) -> Slice (f a, opt x, opt y)
    | Not a -> Not (f a)
    | Neg a -> Neg (f a)
    | Binop (o, a, b) -> Binop (o, f a, f b)
    | Cond { cond; then_; else_ } -> Cond { cond = f cond; then_ = f then_; else_ = f else_ }
    | Filter { arg; filter = x } -> Filter { arg = f arg; filter = filter x }
    | Test { arg; test; negated } ->
        Test { arg = f arg; test = (match test with Is_eq v -> Is_eq (f v) | t -> t); negated }
    | Call c -> Call { c with kwargs = kw c.kwargs }
    | Fn c -> Fn { c with args = List.map f c.args; kwargs = kw c.kwargs }
  in
  { e with e = d }

(* A cursor that walks forward, so locating every token of a tag scans it once. *)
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

let rec path_text e =
  (* Segments collected outside in and joined once: a long chain costs its length, not its square. *)
  let rec go acc e =
    match e.e with
    | Var x -> Some (x :: acc)
    | Attr (a, f) | Index (a, { e = Str f; _ }) -> go ("." :: f :: acc) a
    | Index (a, { e = Int i; _ }) -> go ("[" :: string_of_int i :: "]" :: acc) a
    (* A key read from a path names its lookup too: rows[card.key], so a guard on it guards it. *)
    | Index (a, k) -> (
        match path_text k with Some kp -> go ("[" :: kp :: "]" :: acc) a | None -> None)
    | _ -> None
  in
  Option.map (String.concat "") (go [] e)

let rec exists f e = f e || List.exists (exists f) (children e)

let rec iter f e =
  f e;
  List.iter (iter f) (children e)
