(** Results of pure work kept between compiles of one process (C1: speed before caches, so only in
    memory, never on disk). [lfm dev] and the agent service compile a site again and again in one
    process; a page whose inputs did not change answers from here. A one-shot compile finds the
    table empty and pays only for its keys.

    Generational: {!advance} at the end of a run keeps exactly what that run used, so the table
    holds one site's pages, never their history. Safe to use from several domains. *)

type 'a t

val create : unit -> 'a t

val find : 'a t -> string -> valid:('a -> bool) -> 'a option
(** The value stored under the key, if [valid] holds for it now: a value whose recorded inputs
    changed is dropped. A found value is kept by the next {!advance}. *)

val add : 'a t -> string -> 'a -> unit
(** Stores a value for this run; it survives the next {!advance}. *)

val advance : 'a t -> unit
(** The run is over: everything it did not find or add is dropped. *)

val length : 'a t -> int
(** Values kept from the last run and stored in this one. *)
