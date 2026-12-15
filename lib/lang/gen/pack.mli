type example = { entry : string; matches : string list; misses : string list }
(** One pattern and its positive and negative examples, in source order. *)

type t = (string * example list) list
(** The sections of a language pack and their entries. *)

val sections : string list
(** All section names in the order used by every language. *)

val parse : string -> string -> t
(** [parse lang text] reads the pack for [lang]. Invalid entries name the language and line. *)
