(** The perf family's CPU and animation rules (6.5): animations that lay the page out on every
    frame, transitions of every property and will-change overuse from the style model; touch and
    wheel listeners that hold scrolling up, scroll listeners that force layouts, frame loops, fast
    timers and video playing off the screen, measured as lfm's engine runs the page's scripts. *)

val checks : Check.t list
