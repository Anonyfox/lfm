(** The design family's colour and surface signals: stock accents and violet gradients, gradient
    text, glows and orbs, glass, stock shadows, side stripes, grey body text on dark grounds and
    component-kit tokens. Each check adds its signals to the analysis. *)

val palette_check : Design_base.a -> unit
val gradient_text_check : Design_base.a -> unit
val glow_check : Design_base.a -> unit
val stripes_check : Design_base.a -> unit
val glass_check : Design_base.a -> unit
val surfaces_check : Design_base.a -> unit
val contrast_check : Design_base.a -> unit
val kit_check : Design_base.a -> unit
