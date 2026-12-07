(** The design family (section 13): generator defaults in the look of a page, read from computed
    styles at every viewport and in both schemes. Strong signals are errors of their own rule; weak
    ones only count towards [design.defaults]. [data-reason] exempts an element and its subtree. *)

val rules : Lfm_base.Rule.t list
val checks : Check.t list
