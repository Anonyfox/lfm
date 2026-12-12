(** The design family's type signals: eyebrows, stock typefaces and accent words, emoji, arrows and
    separators, window chrome and monospace microcopy. Each check adds its signals to the analysis.
*)

val eyebrows_check : Design_base.a -> unit
val type_check : Design_base.a -> unit
val emoji_check : Design_base.a -> unit
val arrows_check : Design_base.a -> unit
val chrome_check : Design_base.a -> unit
val mono_check : Design_base.a -> unit
