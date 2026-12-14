(** What design.machine reads of a page (section 13): numbers from the page painted at the desktop
    ({!Pixels}: colours, ramps, blobs, flat surfaces, empty stretches) and from its style model
    ({!Shape} and computed values: centred text, the hero formula, card rows, repeated layouts,
    display type, faces, corners, shadows, glass, gradient text, small uppercase labels). The same
    code counts them for the corpus the model is fitted on and for every page lfm checks. *)

val names : string array
(** Each feature's name, in order. *)

val generator_signals : string list
(** The features generators are known for: their fitted weights are zero or above. *)

val words : (string * string) array
(** What each says in a finding when a page is above, then below, human pages. *)

val of_page : Ctx.t -> float array option
(** The page's features; [None] without a painted page (a printed document). The page must have
    styles ({!Styles.available}). *)
