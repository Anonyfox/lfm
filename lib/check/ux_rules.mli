(** The ux family, as far as markup decides it: form buttons, number fields, disclosures, commands,
    autoplaying media. *)

val forms : Lfm_base.Rule.t
val disclosures : Lfm_base.Rule.t
val summary : Lfm_base.Rule.t
val media : Lfm_base.Rule.t
val rules : Lfm_base.Rule.t list
val checks : Check.t list
