(** The rules of lfm migrate (rewrite/migrate.md 8). *)

val nested : Lfm_base.Rule.t
val duplicate : Lfm_base.Rule.t
val collision : Lfm_base.Rule.t
val config : Lfm_base.Rule.t
val template : Lfm_base.Rule.t
val render : Lfm_base.Rule.t
val variant : Lfm_base.Rule.t
val write : Lfm_base.Rule.t
val deliverable : Lfm_base.Rule.t
val rules : Lfm_base.Rule.t list
