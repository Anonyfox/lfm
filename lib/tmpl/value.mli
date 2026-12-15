(** What templates compute with. [Markup] is trusted HTML that lfm produced (a component's output, a
    call block's body); it is the only value printed unescaped. Config text is never [Markup]. *)

type t =
  | Str of string
  | Int of int
  | Float of float
  | Bool of bool
  | None_
  | List of t list
  | Map of (string * t) list  (** In source order. *)
  | Markup of Html.node list

val truthy : t -> bool
(** Jinja's truthiness: empty strings, lists and maps, zero, [false] and [none] are false. *)

val describe : [ `Str | `Int | `Float | `Bool | `None | `List | `Map | `Markup ] -> string
(** How messages name a kind of value; the checker's shapes use the same words. *)

val kind : t -> string
(** ["a string"], ["a list"], … for messages. *)

val to_json : t -> Lfm_base.Json.t option
(** The value as JSON; [None] when it holds component HTML, which has none. *)

val float_text : float -> string
(** Positional decimal with a fractional part, including [8.0] and [-0.0]. *)

val json_text : float -> string
(** A decimal JSON number which remains a float on reading. *)
