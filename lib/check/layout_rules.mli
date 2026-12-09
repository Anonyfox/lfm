(** The layout family (6.5, tiers 2 and 3): what the laid-out page shows at each screen size, from
    the boxes, lines and pixels Blitz computes. Without scripts: [layout.overflow] (the page scrolls
    sideways), [layout.first-screen] (no legible h1 or no way to act before scrolling),
    [layout.small-text] (text under 9 px, SVG drawings scaled), [layout.split] (a value broken
    across lines), [layout.covered] (text under a pinned layer), [layout.empty] (a stretch with
    nothing legible), [layout.contrast] (text below the WCAG minimum on its real ground) and
    [layout.unverified] (an area the engine cannot lay out yet). With scripts run:
    [layout.no-script] (the heading or most words appear only with JavaScript). *)

val rules : Lfm_base.Rule.t list
val checks : Check.t list

val low_contrast :
  (int * (float * (unit -> string) * float * Styles.variant * bool)) list Ctx.Fact.t
(** Each element and screen where its text misses the WCAG minimum on its real ground, lowest ratio
    first: the ratio, what it stands on (as a function, built only when said), the ratio it needs,
    the screen, and whether the ground is a flat colour (rather than an image or gradient). *)

val headless : Lfm_base.Diagnostic.t -> bool
(** A [layout.first-screen] finding that no main heading shows: what a check that explains its cause
    (a heading that starts hidden) folds in. *)

val blank_first_screen : Lfm_base.Diagnostic.t -> bool
(** Any [layout.first-screen] finding: a page that is only a script's shell explains them all. *)
