(** The output: a typed HTML tree, built by the renderer and serialised once (6.1). Strings in the
    tree are already HTML-safe: source text is kept verbatim, values are escaped when they enter the
    tree. *)

type node =
  | Element of {
      name : string;
      attrs : (string * string option) list;
      children : node list;
      self_closing : bool;
    }  (** [None] is a boolean attribute; [Some v] is printed as [name="v"], [v] already escaped. *)
  | Text of string  (** HTML text, already escaped. *)
  | Raw of string  (** The body of [script] or [style], printed as is. *)
  | Comment of string
  | Doctype of string
  | Origin of string * node list
      (** Nodes written in another file: a component's name, or [""] for the page. Relative paths
          inside resolve from that file's folder (5.4); assemble resolves them and removes the mark.
          Serialised as the children alone. *)

val void : string -> bool
(** Elements that have no end tag: [br], [img], [meta], … *)

val raw_text : string -> bool
(** [script] and [style]: their content is raw text. *)

val escape_text : string -> string
(** For HTML text and double-quoted attribute values: ampersand, angle brackets and both quotes
    become character references. *)

val size : node list -> int
(** [String.length (to_string nodes)], without building the string. *)

val to_string : node list -> string
