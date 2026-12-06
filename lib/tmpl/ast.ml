(** The Jinja subset's syntax tree (section 5). Every node carries its location, so the formatter,
    the checker and every finding point at the exact source. *)

type loc = { line : int; column : int }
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
  | Attr of expr * string  (** [a.b] *)
  | Index of expr * expr  (** [a["k"]], [a[0]] *)
  | Slice of expr * expr option * expr option  (** [a[:3]] *)
  | Not of expr
  | Neg of expr
  | Binop of binop * expr * expr
  | Cond of { cond : expr; then_ : expr; else_ : expr }  (** [a if c else b] *)
  | Filter of { arg : expr; name : string; args : expr list; kwargs : (string * expr) list }
  | Test of { arg : expr; name : string; negated : bool; args : expr list }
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
