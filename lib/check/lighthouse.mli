(** Lighthouse's four category scores (6.5, tier 3), without a browser: performance from Lantern's
    metrics on the load lfm knows ({!Lfm_native.Style.metrics}), scored with Lighthouse 13's
    log-normal curves and weights on its mobile settings; accessibility, best practices and SEO from
    Lighthouse 13's audits and weights, each answered by lfm's DOM, cascade, layout and script
    facts. A failing audit is the warning [lighthouse.<audit-id>]; a metric outside the mobile good
    range is too. *)

type scores = {
  performance : int option;  (** 0–100; [None] without metrics. *)
  accessibility : int option;  (** [None] without styles (or no applicable audit). *)
  best_practices : int option;
  seo : int option;
  metrics : Lfm_native.Style.metrics option;
}

val scores : Ctx.t -> scores

val log_normal : p10:float -> median:float -> float -> float
(** Lighthouse's metric score: 1 down to 0 along a log-normal curve, 0.9 at [p10], 0.5 at the
    median. *)

val rules : Lfm_base.Rule.t list
val checks : Check.t list
