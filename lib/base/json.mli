(** A small JSON value and its compact writer, for [--json] reports. Parsing config (with positions)
    is a separate module, added with the config. *)

type t =
  [ `Null
  | `Bool of bool
  | `Int of int
  | `Float of float
  | `String of string
  | `List of t list
  | `Assoc of (string * t) list ]

val to_buffer : Buffer.t -> t -> unit
val to_string : t -> string

val of_string : string -> (t, string) result
(** Strict JSON, without positions: for answers from lfm's own engines. People's config files go
    through {!Json_src}, which keeps every position. *)
