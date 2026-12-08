(** The layout family (6.5, tier 2): what the laid-out page shows at each screen size without
    scripts, from the boxes Blitz computes. [layout.overflow] (the page scrolls sideways),
    [layout.first-screen] (no legible h1 or no way to act before scrolling) and [layout.small-text]
    (text rendering under 9 px, SVG drawings scaled). *)

val rules : Lfm_base.Rule.t list
val checks : Check.t list

val headless : Lfm_base.Diagnostic.t -> bool
(** A [layout.first-screen] finding that no main heading shows: what a check that explains its cause
    (a heading that starts hidden) folds in. *)

val blank_first_screen : Lfm_base.Diagnostic.t -> bool
(** Any [layout.first-screen] finding: a page that is only a script's shell explains them all. *)
