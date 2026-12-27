(** The design family's section patterns: the hero formula, repeated grids, decorative numbering,
    scroll reveals, proof furniture and stock landing-page sections. Each check adds its signals to
    the analysis. *)

val hero_check : Design_base.a -> unit
val grids_check : Design_base.a -> unit
val numbering_check : Design_base.a -> unit
val motion_check : Design_base.a -> unit
val proof_check : Design_base.a -> unit
val sections_check : Design_base.a -> unit

val imagery : Design_base.a -> bool
(** The page shows an image, a video, a canvas or a drawing. *)
