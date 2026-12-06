(** The seo family's head rules: title, description, language, canonical, robots directives. *)

val metadata : Lfm_base.Rule.t
val listing : Lfm_base.Rule.t
val indexability : Lfm_base.Rule.t
val snippets : Lfm_base.Rule.t
val rules : Lfm_base.Rule.t list
val checks : Check.t list
