(** Parallel work for a compile: pages, serialisation and writes spread over the machine's cores on
    one pool of domains (section 10). Every function keeps the input's order, so output is the same
    however the work was scheduled. *)

type t

val sequential : t
(** Everything on the calling domain: for tests and tiny inputs. *)

val run : ?domains:int -> (t -> 'a) -> 'a
(** Run [f] with a pool of one worker domain per core beside the main domain, started by the first
    map that needs it and ended when [f] returns. [domains] (main included) overrides the core
    count, even above it: tests use it to run a real pool on any machine. [LFM_DOMAINS] caps it
    otherwise. *)

val limit : int -> unit
(** Limit subsequent maps in this process to the number of cores granted to dev. *)

val rest : t -> unit
(** End the pool's worker domains; the next map that needs them starts them again. For a process
    that waits: every collection stops all domains, so parked ones make it cost many times its work.
*)

val background : t -> (t -> 'a) -> 'a
(** Run work nobody waits for at low priority, including its parallel jobs. *)

val map : ?light:bool -> ?heavy:bool -> t -> ('a -> 'b) -> 'a list -> 'b list
(** [List.map], in parallel. Short lists, and maps called from inside a worker, stay on the calling
    domain. An exception in any element is re-raised after the others finish.

    [light]: each element is little work (a file scanned, hashed or written), less than starting the
    pool's domains costs. Such a map never starts them; it uses them once running, for at least 64
    elements.

    [heavy]: each element is much work (an edition of a printable checked), so even two run in
    parallel, one element per chunk. *)

val iter : ?light:bool -> ?heavy:bool -> t -> ('a -> unit) -> 'a list -> unit

(** As {!map}, discarding results. *)

val both : t -> (unit -> 'a) -> (unit -> 'b) -> 'a * 'b
(** [(f (), g ())], with the two at once: [f] on the calling domain, where the maps it calls stay
    parallel, and [g] on the first worker domain free (or on the calling domain, if it gets there
    first; a sequential [t] runs both there). For independent work, such as one engine's call beside
    another stage. An exception in either is re-raised after both finish. *)
