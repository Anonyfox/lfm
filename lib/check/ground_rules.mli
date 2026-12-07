(** The design family's page rules: [design.ground] (no warm off-white grounds, paper textures or
    torn edges, from computed styles and boxes in the light scheme) and [design.media] (no text
    walls in a content section). *)

val rules : Lfm_base.Rule.t list
val checks : Check.t list
