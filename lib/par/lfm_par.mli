(** Parallel work for a compile: pages, serialisation and writes spread over the machine's cores on
    one Eio executor pool (section 10). Every function keeps the input's order, so output is the
    same however the work was scheduled. *)

type t

val sequential : t
(** Everything on the calling domain: for tests and tiny inputs. *)

val run : (t -> 'a) -> 'a
(** Run [f] with a pool of one worker per core beside the main domain, inside [Eio_main.run]. *)

val map : t -> ('a -> 'b) -> 'a list -> 'b list
(** [List.map], in parallel. Lists shorter than the chunk size stay on the calling domain. An
    exception in any element is re-raised after the others finish. *)

val iter : t -> ('a -> unit) -> 'a list -> unit

val domains : t -> int
(** How many domains work: [1] for {!sequential}. *)
