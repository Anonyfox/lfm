(** The perf family's CPU and animation rules (6.5): animations that lay the page out on every
    frame, transitions of every property and will-change overuse from the style model; touch and
    wheel listeners that hold scrolling up, scroll listeners that force layouts, frame loops, fast
    timers and video playing off the screen, measured as lfm's engine runs the page's scripts. *)

val layout_animation : Lfm_base.Rule.t
val transition_all : Lfm_base.Rule.t
val will_change : Lfm_base.Rule.t
val passive_listener : Lfm_base.Rule.t
val scroll_layout : Lfm_base.Rule.t
val frame_loop : Lfm_base.Rule.t
val interval : Lfm_base.Rule.t
val offscreen_video : Lfm_base.Rule.t
val rules : Lfm_base.Rule.t list
val checks : Check.t list
