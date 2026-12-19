(** The Jinja subset's syntax tree (section 5). Every node carries its location, so the formatter,
    the checker and every finding point at the exact source. *)

type loc = { line : int; column : int }

exception Problem of loc * string * string
(** A template problem found while lexing, parsing or structuring: where, what is wrong, the fix.
    Each pass turns it into a finding of its own rule at its boundary. *)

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
  | Filter of { arg : expr; filter : filter }
  | Test of { arg : expr; test : test; negated : bool }
  | Call of { name : string; kwargs : (string * expr) list }
      (** A component call, named arguments only. *)
  | Fn of { name : string; args : expr list; kwargs : (string * expr) list }
      (** A function of the printable dialect ({!Func}): positional arguments, then named ones. *)
  | Caller  (** [caller()] inside a component. *)

(** The fifteen filters (5.2), resolved by the parser with their arguments: a call that does not fit
    its filter is a syntax error, so the checker and the renderer only see calls that fit. *)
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
  | Join of expr option  (** The separator. *)
  | Sort of { attribute : expr option; reverse : expr option; case_sensitive : expr option }
  | Select of { reject : bool; field : expr; test : select_test }
      (** [selectattr], or with [reject] [rejectattr]. *)
  | Map_attr of expr  (** [map(attribute=…)] *)
  | Batch of expr  (** [batch(3)]: the printable dialect only. *)

(** selectattr's test, written as a literal: none, ["defined"], ["none"], or ["eq"] with a value. *)
and select_test = Truthy | Defined | Null | Equals of expr

(** The three tests: [is defined], [is none], [is eq x]. *)
and test = Is_defined | Is_none | Is_eq of expr

val filter_names : string list
(** The fifteen filters' names. *)

val printable_filters : string list
(** The filters the printable dialect adds: [batch]. *)

val filter_name : filter -> string

val filter_usage : string -> string
(** How the filter of this name is called, for a fix: [replace("old", "new")]. *)

val test_name : test -> string

(** What a for loop binds: one name, or two for [k, v in m | items]. *)
type targets = One of string | Pair of string * string

type node =
  | Text of string * loc
  | Verbatim of string * loc  (** A [{% raw %}] block: in HTML, its bytes ship as written. *)
  | Print of expr
  | If of { branches : (expr * node list) list; else_ : node list option; loc : loc }
  | For of { targets : targets; iter : expr; body : node list; empty : node list option; loc : loc }
  | Set of { name : string; value : expr; loc : loc }
  | Call_block of { name : string; kwargs : (string * expr) list; body : node list; loc : loc }

type template = { file : string; nodes : node list }

val target_names : targets -> string list

val children : expr -> expr list
(** The expressions directly inside one. *)

val map_children : (expr -> expr) -> expr -> expr
(** The expression with each expression directly inside it mapped. *)

val locator : loc -> string -> int -> loc
(** [locator base s]: the location of byte offsets in [s], which starts at [base]. Offsets are asked
    in increasing order to stay linear. *)

val path_text : expr -> string option
(** The access path an expression names, if it names one: page.hero.src, page.tags[0]. A string
    index reads as a field (page.hero["src"] is page.hero.src), so a guard on one covers the other;
    a key read from a path names it (page.rows[card.key].host), so a guard covers that lookup too.
*)

val exists : (expr -> bool) -> expr -> bool
(** Whether the predicate holds for the expression or any expression inside it. *)

val iter : (expr -> unit) -> expr -> unit
(** On the expression and every expression inside it, outside in. *)
