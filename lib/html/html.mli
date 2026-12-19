(** The output: a typed HTML tree, built by the renderer and serialised once (6.1). Strings in the
    tree are already HTML-safe: source text is kept verbatim, values are escaped when they enter the
    tree. *)

type at = { file : string; line : int }
(** Where an element was written: the template (a page's or a component's) and the line of its start
    tag. Elements lfm adds itself are {!nowhere}; a parsed foreign page's have [file = ""] and their
    line. Findings about an element point here. *)

val nowhere : at
(** [{ file = ""; line = 0 }]: not written by the author. *)

(** Read by matching; made only through the functions below, so text enters the tree escaped, or
    named as HTML already ({!source_text}), never by accident. *)
type node = private
  | Element of {
      name : string;
      attrs : (string * string option) list;
      children : node list;
      self_closing : bool;
      at : at;
    }  (** [None] is a boolean attribute; [Some v] is printed as [name="v"], [v] already escaped. *)
  | Text of string  (** HTML text, already escaped. *)
  | Raw of string  (** The body of [script] or [style], printed as is. *)
  | Comment of string
  | Doctype of string
  | Origin of string * node list
      (** Nodes written in another file: a component's name, or [""] for the page. Relative paths
          inside resolve from that file's folder (5.4); assemble resolves them and removes the mark.
          Serialised as the children alone. *)
  | Verbatim of string * node list
      (** Bytes the author asked to ship exactly as written ([{% raw %}] in a template), with the
          nodes they parse to: checks read the nodes, the page ships the bytes, and nothing rewrites
          either. *)

val escaped : string -> node
(** Plain text as a text node: escaped on the way in. *)

val source_text : string -> node
(** Text that is HTML already: a template's source as written, a parsed page's text, text taken from
    another node. *)

val el :
  ?attrs:(string * string option) list ->
  ?self_closing:bool ->
  ?at:at ->
  string ->
  node list ->
  node
(** An element; attribute values as in {!node}, already escaped. *)

val with_attrs : node -> (string * string option) list -> node

val with_children : node -> node list -> node
(** The element with other attributes or children; any other node as it is. *)

val raw : string -> node
val comment : string -> node
val doctype : string -> node
val origin : string -> node list -> node
val verbatim : string -> node list -> node

val void : string -> bool
(** Elements that have no end tag: [br], [img], [meta], … *)

(** The language of a raw-text element's text. *)
type lang = Js | Css

val raw_text : string -> lang option
(** The raw-text elements of HTML, by the language of their text: [script] and [style]. *)

val raw_tag : lang -> string
(** The element that holds the language: ["script"] or ["style"]. *)

val escape_text : string -> string
(** For HTML text and double-quoted attribute values: ampersand, angle brackets and both quotes
    become character references. *)

val quoted : string -> string
(** A value as a double-quoted attribute: in double quotes, only ampersands and double quotes as
    references, so script in an [onload] keeps its single quotes. *)

val unescape : string -> string
(** The plain text of escaped text or an attribute value: numeric references, and the named ones
    authors type (HTML 4's Latin-1 letters and symbols, punctuation, arrows); any other name stays
    as written. *)

val held : string -> node list -> int list
(** The places, among the elements named [name] outside a [template] in document order, of those a
    {!Verbatim} holds: what an automatic repair counts past but never writes. *)

val text : node list -> string
(** The plain text of a tree's text nodes. *)

(** An element's attributes: read as plain text, written escaped, so no caller handles escaping. *)
module Attr : sig
  type t = (string * string option) list

  val get : t -> string -> string option
  (** The value as plain text; [None] when absent or boolean. *)

  val mem : t -> string -> bool

  val set : string -> string -> t -> t
  (** Replace or append, escaping the plain-text value. *)

  val remove : string list -> t -> t

  val tokens : t -> string -> string list
  (** A space-separated value ([rel], [class]) as lowercase tokens. *)
end

val element : string -> (string * string) list -> node
(** A void element (a [<meta>], a [<link>]) with plain-text attributes. *)

val size : node list -> int
(** [String.length (to_string nodes)], without building the string. *)

val to_string : node list -> string
(** The HTML, every attribute value quoted. *)

val compact : node list -> string
(** The HTML lfm ships: attribute values without quotes where HTML reads them the same (never on an
    element written with [/>]). Text, white space and raw content are written as they are. *)

val without_comments : node list -> node list
(** The tree without comments, the text around each joined as a browser's tree has it. *)
