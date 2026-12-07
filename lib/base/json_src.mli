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
  | Object of (key * t) list  (** In source order; keys are unique (see {!parse}). *)

and key = { name : string; key_span : span }

val parse : file:string -> string -> (t, Diagnostic.t list) result
(** The document, or every problem found: a syntax error stops parsing (one finding,
    [config.invalid]); duplicate keys are all reported ([config.duplicate-key]), and a document with
    any of them is not returned. *)

val location : file:string -> span -> Diagnostic.location

val canonical : file:string -> string -> (string, Diagnostic.t list) result
(** The document in its canonical form, for lfm fmt: two spaces a level, one key a line, an array of
    plain values on one line where it fits in 100 columns; keys keep their order and numbers their
    spelling. *)
