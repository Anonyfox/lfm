(** images.generated (rewrite/defaults.md 3): an image whose metadata says it was generated
    ({!Lfm_native.Provenance}) where the concept plans no generated image, or standing in for a
    person, the product or a place. *)

val generated : Lfm_base.Rule.t
val checks : Check.t list
