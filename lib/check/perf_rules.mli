(** The perf family, as far as the page decides it: size, embeds, image hints, viewport, DOM
    budgets, eager video. *)

val html_size : Lfm_base.Rule.t
val html_heavy : Lfm_base.Rule.t
val inline_assets : Lfm_base.Rule.t
val images : Lfm_base.Rule.t
val viewport : Lfm_base.Rule.t
val budgets : Lfm_base.Rule.t
val video : Lfm_base.Rule.t
val rules : Lfm_base.Rule.t list
val checks : Check.t list
