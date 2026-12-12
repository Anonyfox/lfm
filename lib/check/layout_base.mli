(** The layout family's shared ground (6.5, tier 2): its rules, what a first-screen finding says,
    the screens each rule judges, and what a visitor can read on them. *)

(** {1 Rules} *)

val overflow : Lfm_base.Rule.t
val first_screen : Lfm_base.Rule.t
val small_text : Lfm_base.Rule.t
val split : Lfm_base.Rule.t
val broken_words : Lfm_base.Rule.t
val covered : Lfm_base.Rule.t
val empty : Lfm_base.Rule.t
val contrast : Lfm_base.Rule.t
val unverified : Lfm_base.Rule.t
val no_script : Lfm_base.Rule.t

(** {1 What a first-screen finding says} *)

val no_heading : string
(** How a [layout.first-screen] finding about the heading starts. *)

val no_action : string
(** How a [layout.first-screen] finding about a way to act starts. *)

val headless : Lfm_base.Diagnostic.t -> bool
(** A [layout.first-screen] finding that no main heading shows. *)

val blank_first_screen : Lfm_base.Diagnostic.t -> bool
(** Any [layout.first-screen] finding. *)

(** {1 Screens and what shows on them} *)

val screens : Styles.variant list
(** The light screens: phone, tablet and desktop. *)

val screen_name : Styles.variant -> string
(** [390×844]. *)

val names : Styles.variant list -> string
(** Screens' names joined with "and". *)

val legible : Frames.t -> Ctx.t -> Styles.variant -> int -> bool
(** A visitor reads it: shown at half opacity or more, visible, not inside a closed dialog or
    details. *)

val settled : Frames.t -> int -> bool
(** Boxes lfm can trust: outside every area whose layout it cannot verify yet ({!Frames.gap}). *)

val unseen : bool array Ctx.Fact.t
(** Elements markup keeps from every reader ([script], [hidden] text, [aria-hidden]…), once per
    page. *)

val wordy : string -> int -> int -> bool
(** The text between the two offsets has at least two characters that are not white space. *)
