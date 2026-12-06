(** The Jinja subset's syntax tree (section 5). Every node carries its location, so the formatter,
    the checker and every finding point at the exact source. *)

type loc = { line : int; column : int }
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

let filters =
  [
    ("lower", Lower);
    ("upper", Upper);
    ("trim", Trim);
    ("replace", Replace);
    ("length", Length);
    ("first", First);
    ("last", Last);
    ("join", Join);
    ("reverse", Reverse);
    ("sort", Sort);
    ("selectattr", Selectattr);
    ("rejectattr", Rejectattr);
    ("map", Map_attr);
    ("items", Items);
    ("tojson", Tojson);
  ]

let tests = [ ("defined", Is_defined); ("none", Is_none); ("eq", Is_eq) ]
let filter_name f = fst (List.find (fun (_, g) -> g = f) filters)
let test_name t = fst (List.find (fun (_, u) -> u = t) tests)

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

(* Whether [f] holds for the expression or any expression inside it. *)
let rec exists f (e : expr) =
  f e
  ||
  match e.e with
  | Str _ | Int _ | Float _ | Bool _ | None_ | Var _ | Caller -> false
  | Attr (a, _) | Not a | Neg a -> exists f a
  | Index (a, b) | Binop (_, a, b) -> exists f a || exists f b
  | Slice (a, x, y) ->
      exists f a
      || Option.fold ~none:false ~some:(exists f) x
      || Option.fold ~none:false ~some:(exists f) y
  | List l -> List.exists (exists f) l
  | Map l -> List.exists (fun (_, x) -> exists f x) l
  | Cond { cond; then_; else_ } -> exists f cond || exists f then_ || exists f else_
  | Filter { arg; args; kwargs; _ } ->
      exists f arg || List.exists (exists f) args || List.exists (fun (_, x) -> exists f x) kwargs
  | Test { arg; args; _ } -> exists f arg || List.exists (exists f) args
  | Call { kwargs; _ } -> List.exists (fun (_, x) -> exists f x) kwargs
