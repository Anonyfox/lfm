(** The a11y family: alt text, names, relationships, ARIA states, focus, link purpose. *)

val images : Lfm_base.Rule.t
val controls : Lfm_base.Rule.t
val relationships : Lfm_base.Rule.t
val aria : Lfm_base.Rule.t
val focus : Lfm_base.Rule.t
val link_purpose : Lfm_base.Rule.t
val rules : Lfm_base.Rule.t list
val checks : Check.t list
