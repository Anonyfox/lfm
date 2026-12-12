(** The layout family's frame-by-frame rules: the page scrolled half a screen at a time, as a
    visitor sees it. *)

val covered_check : Check.t
(** [layout.covered]: text under a pinned layer. *)

val empty_check : Check.t
(** [layout.empty]: a stretch with nothing legible. *)
