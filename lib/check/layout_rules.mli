(** The layout family (6.5, tiers 2 and 3): what the laid-out page shows at each screen size, from
    the boxes, lines and pixels Blitz computes. Without scripts: [layout.overflow] (the page scrolls
    sideways), [layout.first-screen] (no legible h1 or no way to act before scrolling),
    [layout.small-text] (text under 9 px, SVG drawings scaled), [layout.split] (a value broken
    across lines), [layout.broken-words] (a word broken without a hyphen), [layout.covered] (text
    under a pinned layer), [layout.empty] (a stretch with nothing legible), [layout.contrast] (text
    below the WCAG minimum on its real ground) and [layout.unverified] (an area the engine cannot
    lay out yet). With scripts run: [layout.no-script] (the heading or most words appear only with
    JavaScript). *)

val rules : Lfm_base.Rule.t list
val checks : Check.t list

type contrast = {
  ratio : float;
      (** Its text's lowest ratio on that screen, against the ground painted under it. *)
  said : unit -> string;
      (** The colours, as a finding names them ([#777777 on #ffffff]); built only when said. *)
  need : float;  (** WCAG's minimum for its size and weight: 4.5, or 3 for large text. *)
  variant : Styles.variant;
  flat : bool;  (** The ground is a flat colour, not an image or gradient. *)
}

val contrast_of : Ctx.t -> int -> Styles.variant -> contrast option
(** The element's text at its lowest ratio on that screen; [None] for an element without legible
    text of its own there. Measured for the whole page on the first call: for tools, not checks. *)

val low_contrast : (int * contrast) list Ctx.Fact.t
(** Those that miss the minimum, lowest ratio first. *)

val legible : Frames.t -> Ctx.t -> Styles.variant -> int -> bool
(** A visitor reads it: shown at half opacity or more, visible, not in a closed dialog or details.
*)

val on_first_screen : Frames.t -> Ctx.t -> Styles.variant -> int -> bool
(** Shown before any scrolling, as [layout.first-screen] judges: a box of more than 2 px on the
    screen, legible; or inside an area lfm cannot lay out yet. *)

val control : Dom.t -> int -> bool
(** A way to act: a link, button, form field, summary, or an element made one by its role or
    tabindex. *)

val wide : Ctx.t -> Styles.variant -> float * (int * float * float) list
(** How wide the page lays out at this screen, and the outermost elements past its right edge with
    their left and right edges, widest first: what [layout.overflow] reports. *)

val headless : Lfm_base.Diagnostic.t -> bool
(** A [layout.first-screen] finding that no main heading shows: what a check that explains its cause
    (a heading that starts hidden) folds in. *)

val blank_first_screen : Lfm_base.Diagnostic.t -> bool
(** Any [layout.first-screen] finding: a page that is only a script's shell explains them all. *)
