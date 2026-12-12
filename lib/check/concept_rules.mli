(** concept.fidelity (section 12): the built page holds to its concept.md's typefaces, palette,
    planned imagery and copy phrases. Runs only on pages given their concept ({!Page.concept}). *)

val checks : Check.t list

val families : string -> string list
(** The typefaces of a font-family stack, normalised; generic families and [var()] left out. *)

val declared : Lfm_palette.Color.t list -> Lfm_palette.Color.t -> bool
(** A colour the palette allows: a declared one in any opacity, a close tint of one, or translucent
    black or white as shading. *)
