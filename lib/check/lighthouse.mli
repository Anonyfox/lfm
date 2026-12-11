(** Lighthouse's four category scores (6.5, tier 3), without a browser: performance from Lantern's
    metrics on the load lfm knows ({!Lfm_native.Style.metrics}), scored with Lighthouse 13's
    log-normal curves and weights on its mobile settings; accessibility, best practices and SEO from
    Lighthouse 13's audits and weights, each answered by lfm's DOM, cascade, layout and script
    facts. A failing audit is the warning [lighthouse.<audit-id>]; a metric outside the mobile good
    range is too. *)

type outcome = Passed | Not_applicable | Failed of string list  (** What each failure names. *)

type audit_result = {
  audit : string;  (** Lighthouse's audit id: [image-alt]. *)
  group : [ `Accessibility | `Best_practices | `Seo ];
  aweight : float;  (** Its weight in its category. *)
  atitle : string;  (** What passing means, as Lighthouse titles it. *)
  afix : string;
  outcome : outcome;
}

type metric_result = {
  metric : string;  (** Lighthouse's audit id: [largest-contentful-paint]. *)
  short : string;  (** [LCP]. *)
  mtitle : string;  (** [Largest Contentful Paint]. *)
  measured : float;  (** Milliseconds, or the shift score for CLS. *)
  mscore : float;  (** 0 to 1 on Lighthouse's mobile curve. *)
  share : float;  (** Its weight in performance. *)
  milliseconds : bool;
  advice : string;  (** What improves it. *)
}

type scores = {
  performance : int option;  (** 0–100; [None] without metrics. *)
  accessibility : int option;  (** [None] without styles (or no applicable audit). *)
  best_practices : int option;
  seo : int option;
  metrics : Lfm_native.Style.metrics option;
  audits : audit_result list;  (** Every audit of the three categories, as judged. *)
}

val metric_results : Lfm_native.Style.metrics -> metric_result list
(** The five scored metrics with their scores and weights, in Lighthouse's order. *)

val scores : Ctx.t -> scores

val none : scores
(** No score: what a printed document has, which no browser loads. *)

val log_normal : p10:float -> median:float -> float -> float
(** Lighthouse's metric score: 1 down to 0 along a log-normal curve, 0.9 at [p10], 0.5 at the
    median. *)

val rules : Lfm_base.Rule.t list
val checks : Check.t list
