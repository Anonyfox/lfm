(** The layout family's static rules: what the boxes and lines of each light screen show without
    scrolling or scripts. *)

val overflow_check : Check.t
(** [layout.overflow]: the page scrolls sideways. *)

val first_screen_check : Check.t
(** [layout.first-screen]: no legible h1 or no way to act before scrolling. *)

val small_check : Check.t
(** [layout.small-text]: text under 9 px, SVG drawings scaled. *)

val split_check : Check.t
(** [layout.split]: a value broken across lines. *)

val broken_check : Check.t
(** [layout.broken-words]: a word broken without a hyphen. *)

val wide : Ctx.t -> Styles.variant -> float * (int * float * float) list
(** How wide the page lays out at this screen, and the outermost elements past its right edge with
    their left and right edges, widest first. *)

val control : Dom.t -> int -> bool
(** A way to act: a link, button, form field, summary, or an element made one by its role or
    tabindex. *)

val on_first_screen : Frames.t -> Ctx.t -> Styles.variant -> int -> bool
(** Shown before any scrolling: a box of more than 2 px on the screen, legible; or inside an area
    lfm cannot lay out yet. *)
