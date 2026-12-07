(** [perf.fonts]: the page's [@font-face] rules as the browser parsed them, their sources identified
    by their bytes, and its font preloads. *)

val rules : Lfm_base.Rule.t list
val checks : Check.t list
