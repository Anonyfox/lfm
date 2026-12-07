(** The rules templates report. *)

val syntax : Lfm_base.Rule.t
val structure : Lfm_base.Rule.t
val bindings : Lfm_base.Rule.t
val render : Lfm_base.Rule.t
val value : Lfm_base.Rule.t

val empty : Lfm_base.Rule.t
(** [template.empty]: a printed value is empty, or a loop has nothing to loop over and no [else]. *)

val unused : Lfm_base.Rule.t
(** [template.unused]: a component nothing calls. *)
