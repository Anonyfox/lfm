(** Every family's checks, planned once. Linking this module defines every check rule. *)

val checks : Check.t list
val engine : Engine.t

val levels : Lfm_base.Json.t option -> Lfm_base.Rule_id.t -> Page.level option
(** A page's [rules] config ([{"design.mono": "off"}]) as levels; the schema has already refused
    malformed values, so anything else is the default. *)
