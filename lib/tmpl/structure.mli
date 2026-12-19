(** The HTML structure of a template (5.5). Reads tags, attributes, comments and the raw text of
    [script] and [style] across template nodes, so every expression knows where it lands, and
    enforces what makes a template a clean tree:
    - a block ([if], [for], [call]) holds whole elements, or whole attributes inside a start tag;
    - every non-void element is closed explicitly and nested properly;
    - no expression in a tag or attribute name, an unquoted attribute value, a comment, an [on*]
      handler, an attribute a framework evaluates (Alpine, Vue, htmx, Angular, Knockout,
      hyperscript), [srcdoc], a refresh [<meta>]'s content, an SVG animation of [href], or an SVG or
      MathML script or style;
    - in a script or style: none inside a string, template literal, regular expression or comment,
      none in CSS outside a declaration's value, and none where the element's end tag could begin.
*)

(** A piece of an attribute value, a raw element's body or a JS or CSS file. *)
type part =
  | Lit of string  (** Text as written. *)
  | Hole of Ast.expr  (** An expression, printed there. *)

type attr = private
  | Attr of { name : string; value : part list option; out : out; loc : Ast.loc }
      (** [value]: as written, [None] for a boolean attribute; [out]: how it prints. *)
  | Attr_if of { branches : (Ast.expr * attr list) list; else_ : attr list option; loc : Ast.loc }

(** How an attribute prints, decided once while structuring: a render only splices values in. *)
and out =
  | Bare  (** A boolean attribute. *)
  | Fixed of string  (** No value printed: the text, ready to write between double quotes. *)
  | Spliced of { pieces : piece list; url : bool; style : bool }
      (** Values printed: [url], the scheme is checked; [style], each value is a CSS value. *)

and piece =
  | Written of { raw : string; quoted : string }
      (** Text as written, and ready to write between double quotes. *)
  | Printed of Ast.expr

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
  | Raw_element of { lang : Lit.lang; attrs : attr list; body : part list; loc : Ast.loc }
      (** A script ([Js]) or style ([Css]) element in HTML: its [Hole]s print JS literals or CSS
          values. *)
  | Comment of string
  | Doctype of string
  | Verbatim of { bytes : string; children : node list; loc : Ast.loc }
      (** A [{% raw %}] block between elements: whole elements, shipped as [bytes]; [children] is
          what they parse to, for the checks. *)
  | If of { branches : (Ast.expr * node list) list; else_ : node list option; loc : Ast.loc }
  | For of {
      targets : Ast.targets;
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

val build_text : Ast.template -> (part list, Lfm_base.Diagnostic.t) result
(** A config string that is a template (the strings of [jsonld], 5.7): text and values; blocks and
    component HTML are refused. *)

val build_raw : lang:Lit.lang -> Ast.template -> (part list, Lfm_base.Diagnostic.t) result
(** A [.js] or [.css] file as a template: literal text and values. A value inside a string or
    comment is an error, and blocks belong to HTML. *)

val iter : ?node:(node -> unit) -> expr:(Ast.expr -> unit) -> node list -> unit
(** [node] on every node and [expr] on every expression in it (attributes and raw bodies included),
    in document order. *)
