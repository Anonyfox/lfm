(** Strict JSON (RFC 8259) with a position on every value and every key: config findings point at
    the exact file, line and key that supplied a value (section 2). No comments, no trailing commas;
    each is an error with a fix, never silently accepted. *)

type pos = { line : int; column : int; offset : int }
(** [line] and [column] are 1-based; [column] counts characters (code points), [offset] bytes. *)

type span = { start : pos; stop : pos }

type t = { value : value; span : span }

and value =
  | Null
  | Bool of bool
  | Int of int  (** An integer literal that fits in [int]. *)
  | Float of float  (** Any other number. *)
  | String of string
  | Array of t list
  | Object of (key * t) list  (** In source order; a duplicated key keeps its first value. *)

and key = { name : string; key_span : span }

val parse : file:string -> string -> (t, Diagnostic.t list) result
(** The document, or every problem found: a syntax error stops parsing (one finding,
    [config.invalid]); duplicate keys are all reported ([config.duplicate-key]) and the document is
    still returned only when there is no other problem. *)

val location : file:string -> span -> Diagnostic.location

val to_json : t -> Json.t
(** Drops positions. *)
