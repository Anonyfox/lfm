(** Results of pure work kept between compiles of one process (C1: speed before caches). [lfm dev]
    and the agent service compile a site again and again in one process; a page whose inputs did not
    change answers from here. A one-shot compile finds the table empty and pays only for its keys;
    only verified pages are also kept on disk, through {!Stage.export}, where a measurement
    justified it (design 6.3).

    Each [scope] (a site's root) is generational on its own: {!advance} at the end of a run keeps
    exactly what that run used, so the table holds each site's pages, never their history, and
    compiling another site in between drops nothing. Safe to use from several domains. *)

type 'a t

val create : unit -> 'a t

val find : 'a t -> scope:string -> string -> valid:('a -> bool) -> 'a option
(** The value stored under the key, if [valid] holds for it now: a value whose recorded inputs
    changed is dropped. A found value is kept by the next {!advance}. *)

val add : 'a t -> scope:string -> string -> 'a -> unit
(** Stores a value for this run; it survives the next {!advance}. *)

val advance : 'a t -> scope:string -> unit
(** The scope's run is over: everything it did not find or add is dropped. *)
