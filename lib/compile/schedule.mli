type t
(** Verification in a live build. Paths here are page paths, as in discovery. *)

type priority = Waiting | Browser | Other

exception Stale
(** The run lost an input. Finished pages survive in their ordinary stage. *)

type retries

val retries : unit -> retries
(** Start counting cancellations for one run and all its retries. *)

val retry : t -> unit
(** Charge each cancelled page once, regardless of how many saves invalidated it. *)

val changing : t -> string list
(** Pages cancelled twice that must now finish. *)

val stale : t -> string -> bool
(** Whether to skip the remaining work for this page. *)

type rendered

val page : t -> string -> string -> unit
(** Record a page's serialised output before verification can report an early error. *)

val rendered : t -> rendered
(** This run's serialised pages, for comparison on the next run. *)

val changed : t -> string list
(** The changed pages already known when an early error arrives. *)

val create :
  ?previous:rendered -> ?grant:(unit -> int) -> retries -> rank:(unit -> string -> priority) -> t
(** A new run. [grant] renews the CPU share. Take a fresh snapshot of priorities before each batch.
*)

val invalidate : t -> string list -> unit
(** Drop work for these pages at the next boundary between stages. *)

val cancelled : t -> string list
(** The pages invalidated since this run began. *)

val check : t -> unit
(** Raise [Stale] if any page needs another run. *)

val pending : t -> string list -> unit
(** Set the pages awaiting verification, narrowed to actual misses when their keys are known. *)

val remaining : t -> string list option
(** The pages still in verification, or [None] before rendering finishes. *)

val finished : t -> string -> unit
(** Remove one completed page before reporting its findings. *)

val batches :
  t -> path:('a -> string) -> (checkpoint:(unit -> unit) -> 'a list -> 'b) -> 'a list -> 'b list
(** Verify misses in priority order, dropping invalid batches and finishing unaffected ones. *)
