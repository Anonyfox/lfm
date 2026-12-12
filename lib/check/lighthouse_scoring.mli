(** Lighthouse's performance scoring, as Lighthouse 13 scores it: its log-normal curves and the five
    metrics with their mobile curves and weights. *)

val log_normal : p10:float -> median:float -> float -> float
(** Lighthouse's metric score: 1 down to 0 along a log-normal curve, 0.9 at [p10], 0.5 at the
    median. *)

val two_decimals : float -> float
(** Rounded to two decimals, as Lighthouse rounds scores. *)

type metric = {
  mid : string;  (** Lighthouse's audit id: [largest-contentful-paint]. *)
  acronym : string;  (** [LCP]. *)
  mweight : float;  (** Its weight in performance. *)
  p10 : float;
  median : float;
  value : Lfm_native.Style.metrics -> float;
  unit_ : [ `Ms | `Score ];
  mfix : string;  (** What improves it. *)
}

val metrics_table : metric list
(** The five scored metrics, in Lighthouse's order. *)

val metric_score : Lfm_native.Style.metrics -> metric -> float
(** The metric's score on its curve, rounded as Lighthouse rounds it. *)
