(** The html family: the document's frame, the content model, IDs, references between elements,
    embedded JSON. *)

val document : Lfm_base.Rule.t
val charset : Lfm_base.Rule.t
val content_model : Lfm_base.Rule.t
val ids : Lfm_base.Rule.t
val references : Lfm_base.Rule.t
val json : Lfm_base.Rule.t
val rules : Lfm_base.Rule.t list
val checks : Check.t list
