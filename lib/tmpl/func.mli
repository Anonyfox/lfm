(** Functions of the printable dialect (6.6): [range] here, the seeded generators injected by the
    printable. Called as in Jinja, with positional arguments, then named ones. Pages have none. *)

type t = {
  name : string;
  params : (string * Value.t option) list;  (** In order; [None]: required, else its default. *)
  shape : Shape.t list -> Shape.t;
      (** What a call returns, from its arguments' shapes in [params] order. *)
  run : Value.t list -> (Value.t, string * string) result;
      (** The arguments in [params] order; [Error (what, fix)] for a value it cannot use. *)
}

type 'a arg = Given of 'a | Default of Value.t

val bind : t -> 'a list -> (string * 'a) list -> ('a arg list, string * string) result
(** Positional arguments, then named ones, onto [params]: too many, an unknown or repeated name, or
    a missing required one is [Error (what, fix)]. *)

val range : t
(** Jinja's [range(stop)], [range(start, stop)], [range(start, stop, step)], at most 10,000 numbers:
    a template cannot be stopped once it runs (6.6). *)

val names : string list
(** Every function name of the dialect, [range] and the generators: what the parser calls. *)

val int_arg : string -> string -> Value.t -> (int, string * string) result
(** [int_arg fn param v]: an integer argument, or the finding for another kind. *)

val str_arg : string -> string -> Value.t -> (string, string * string) result
val bool_arg : string -> string -> Value.t -> (bool, string * string) result

val strings_arg : string -> string -> Value.t -> (string list, string * string) result
(** A list of strings or numbers, each as text. *)
