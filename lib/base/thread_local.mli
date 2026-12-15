type 'a t
(** A dynamically scoped value private to one system thread. *)

val create : unit -> 'a t
(** A key with no value on any thread. *)

val get : 'a t -> 'a option
(** The calling thread's current binding, [None] outside a scope or when suspended. *)

val with_value : 'a t -> 'a option -> (unit -> 'b) -> 'b
(** Bind a value or suspend it with [None] until the call returns or raises. *)
