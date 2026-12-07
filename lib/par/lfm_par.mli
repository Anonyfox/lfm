(** Parallel work for a compile: pages, serialisation and writes spread over the machine's cores on
    one Eio executor pool (section 10). Every function keeps the input's order, so output is the
    same however the work was scheduled. *)

type t

type io = {
  net : [ `Generic ] Eio.Net.ty Eio.Resource.t;
  clock : float Eio.Time.clock_ty Eio.Resource.t;
}
(** The network and the clock of the run, for the few things lfm does over the network
    ([lfm check <url>]). *)

val io : t -> io option
(** [None] for {!sequential}: work that needs the network asks {!run} for it. *)

val sequential : t
(** Everything on the calling domain: for tests and tiny inputs. *)

val run : ?domains:int -> (t -> 'a) -> 'a
(** Run [f] with a pool of one worker per core beside the main domain, inside [Eio_main.run].
    [domains] (main included) overrides the core count, even above it: tests use it to run a real
    pool on any machine. [LFM_DOMAINS] caps it otherwise. *)

val map : t -> ('a -> 'b) -> 'a list -> 'b list
(** [List.map], in parallel. Short lists, and maps called from inside a worker, stay on the calling
    domain. An exception in any element is re-raised after the others finish. *)

val iter : t -> ('a -> unit) -> 'a list -> unit
