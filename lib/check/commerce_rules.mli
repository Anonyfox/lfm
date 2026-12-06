(** The commerce family's first part: secret keys, legal links. *)

val secrets : Lfm_base.Rule.t
val legal : Lfm_base.Rule.t
val rules : Lfm_base.Rule.t list
val checks : Check.t list

val secret_at : string -> int option
(** Where the first Stripe secret-shaped value starts ([sk_], [rk_], [whsec_] and at least 16
    letters or digits): compile runs it over every shipped text file and config value. *)

val secret_message : string
val secret_fix : string
