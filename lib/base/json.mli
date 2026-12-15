(** A small JSON value, its compact writer (for [--json] reports and engine requests) and a reader
    without positions (for engine answers). Config files are read by {!Json_src}, which keeps every
    position. The writer always produces valid UTF-8 and the shortest exact form of each float. *)

type t =
  [ `Null
  | `Bool of bool
  | `Int of int
  | `Float of float
  | `String of string
  | `List of t list
  | `Assoc of (string * t) list ]

val shortest_float : float -> string
(** The shortest decimal that reads back as the same float: [0.1], not [0.10000000000000001]. *)

val escape : Buffer.t -> string -> unit
(** A string as a JSON string literal, quotes included: control characters escaped, the rest as is.
*)

val to_string : t -> string

val typed : float:(float -> string) -> t -> string
(** Compact escapes and an explicit representation for finite floats, for consumers that distinguish
    [1.0] from [1]. *)

val of_string : string -> (t, string) result
(** Strict JSON, without positions: for answers from lfm's own engines. People's config files go
    through {!Json_src}, which keeps every position. *)
