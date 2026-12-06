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

val targets : ?par:Lfm_par.t -> ?on_wait:(unit -> unit) -> string list -> summary
(** [on_wait] is called once when another compile holds a site's lock. *)
