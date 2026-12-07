(** [lfm compile], end to end (section 7): each target discovered; targets inside one site merged
    into one run; the site locked, compiled, and published only when it has no errors; the image
    cache swept after a full build. *)

type summary = {
  pages : int;  (** Pages compiled: the ones in scope. *)
  findings : Lfm_base.Diagnostic.t list;
  published : string list;  (** The output folders written. *)
  encoded : int;  (** Image files encoded now (6.4). *)
  encode_seconds : float;  (** Time spent encoding them. *)
}

val targets :
  ?par:Lfm_par.t ->
  ?on_wait:(unit -> unit) ->
  ?around:(Lfm_site.Discover.project -> (unit -> summary) -> summary) ->
  string list ->
  summary
(** [on_wait] is called once when another compile holds a site's lock; [around] wraps each project's
    compile (the agent service records its verdict there). *)

val projects : string list -> (Lfm_site.Discover.project, Lfm_base.Diagnostic.t list) result list
(** The projects the targets name, targets in one site merged, in mention order. *)

val one : par:Lfm_par.t -> on_wait:(unit -> unit) -> Lfm_site.Discover.project -> summary
(** One project compiled under its lock, published when it has no errors. *)

val held : par:Lfm_par.t -> Lfm_site.Discover.project -> summary
(** [one] for a caller that already holds the project's {!Lock}. *)

val root_of : Lfm_site.Discover.project -> string
(** The folder a project's lock, state and output belong to. *)

val locked_out : Lock.failure -> summary
(** A lock that could not be taken, as the finding [lfm compile] reports. *)
