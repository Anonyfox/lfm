(** The HTML structure of a template (5.5). Reads tags, attributes, comments and the raw text of
    [script] and [style] across template nodes, so every expression knows where it lands, and
    enforces what makes a template a clean tree:
    - a block ([if], [for], [call]) holds whole elements, or whole attributes inside a start tag;
    - every non-void element is closed explicitly and nested properly;
    - no expression in a tag or attribute name, an unquoted attribute value, a comment, an [on*]
      handler, or inside a JS or CSS string literal. *)

type part =
  | Lit of string
  | Hole of Ast.expr  (** An attribute value: literal text and expressions. *)

type attr =
  | Attr of { name : string; value : part list option; loc : Ast.loc }
      (** [None]: a boolean attribute. *)
  | Attr_if of { branches : (Ast.expr * attr list) list; else_ : attr list option; loc : Ast.loc }

type node =
  | Text of string * Ast.loc  (** Source text, verbatim (already HTML). *)
  | Print of Ast.expr  (** In HTML text. *)
  | Element of {
      name : string;
      attrs : attr list;
      children : node list;
      self_closing : bool;
      loc : Ast.loc;
    }
  | Raw_element of { name : string; attrs : attr list; body : part list; loc : Ast.loc }
      (** [script] or [style]: [Hole]s are JS literals or CSS values. *)
  | Comment of string
  | Doctype of string
  | If of { branches : (Ast.expr * node list) list; else_ : node list option; loc : Ast.loc }
  | For of {
      targets : string list;
      iter : Ast.expr;
      body : node list;
      empty : node list option;
      uses_loop : bool;  (** The body reads [loop]: only then is it built per item. *)
      loc : Ast.loc;
    }
  | Set of { name : string; value : Ast.expr; loc : Ast.loc }
  | Call_block of {
      name : string;
      kwargs : (string * Ast.expr) list;
      body : node list;
      loc : Ast.loc;
    }

val build : Ast.template -> (node list, Lfm_base.Diagnostic.t) result

val url_attr : string -> bool
(** Attributes whose value is a URL: [href], [src], [action], [srcset], … *)

val build_raw : js:bool -> Ast.template -> (part list, Lfm_base.Diagnostic.t) result
(** A [.js] or [.css] file as a template: literal text and values. A value inside a string or
    comment is an error, and blocks belong to HTML. *)

val exists_expr : (Ast.expr -> bool) -> node list -> bool
(** Whether the predicate holds for any expression in the nodes, attributes and raw bodies included.
*)

val iter : ?node:(node -> unit) -> expr:(Ast.expr -> unit) -> node list -> unit
(** [node] on every node and [expr] on every expression in it (attributes and raw bodies included),
    in document order. *)
