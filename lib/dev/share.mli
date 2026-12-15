type t

val create : sw:Eio.Switch.t -> t
(** Join the user's CPU share until the switch closes. Idle sites hold no slots. *)

val run : t -> waiting:bool -> (unit -> 'a) -> 'a
(** Give a compile or drawing a grant on its worker thread. Waiting sessions take precedence. *)

val renew : t -> waiting:bool -> int
(** Yield between verification batches and return the new number of cores. Only inside [run]. *)
