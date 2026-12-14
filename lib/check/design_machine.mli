(** design.machine (section 13): whether a page looks like what site generators make by default,
    from {!Design_features} under the fitted {!Design_machine_model}; silent until a fit exists. And
    design.cross-page: content sections that look the same on different pages, compared by
    perceptual hashes of the page painted at the desktop ({!Pixels.phash}), in the site rules. *)

val machine : Lfm_base.Rule.t
val cross_page : Lfm_base.Rule.t
val rules : Lfm_base.Rule.t list
val checks : Check.t list

type score = {
  logit : float;  (** Above the threshold when positive. *)
  signals : string list;  (** Up to three, worded in the direction they moved. *)
}

val score : Design_machine_model.t -> float array -> score

val looks : Ctx.t -> (int64 * string * Lfm_base.Diagnostic.location) list
(** Each content section's hash, its heading and where it is; shared components (_shared/) and
    sections under 160 px are left out. *)
