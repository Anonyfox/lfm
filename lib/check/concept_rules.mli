(** concept.fidelity (section 12): the built page holds to its concept.md's typefaces, palette,
    planned imagery and copy phrases. Runs only on pages given their concept ({!Page.concept}). *)

val fidelity : Lfm_base.Rule.t
val rules : Lfm_base.Rule.t list
val checks : Check.t list

val in_order : ?gap:int -> string -> string -> bool
(** The phrase's words in order in the text, at most [gap] (default 5) words apart. *)

val inflections : string -> string list
(** English inflections of the phrase's last word. *)

val families : string -> string list

val declared : Lfm_palette.Color.t list -> Lfm_palette.Color.t -> bool
(** A colour the palette allows: a declared one in any opacity, a close tint of one, or translucent
    black or white as shading. *)
(** The typefaces of a font-family stack, normalised; generic families and [var()] left out. *)
