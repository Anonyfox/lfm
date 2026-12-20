(* Lighthouse's performance scoring (6.5, tier 3), as Lighthouse 13 scores it
   (shared/statistics.js, core/audits/audit.js): its log-normal curves, and the five metrics with
   their mobile curves, weights and what improves each. *)
module S = Lfm_native.Style

let erf x =
  let sign = if x < 0. then -1. else 1. in
  let x = Float.abs x in
  let a1 = 0.254829592
  and a2 = -0.284496736
  and a3 = 1.421413741
  and a4 = -1.453152027
  and a5 = 1.061405429
  and p = 0.3275911 in
  let t = 1. /. Float.fma p x 1. in
  let y = t *. Float.fma t (Float.fma t (Float.fma t (Float.fma t a5 a4) a3) a2) a1 in
  sign *. (1. -. (y *. Float.exp (-.x *. x)))

let log_normal ~p10 ~median value =
  if value <= 0. then 1.
  else
    let inverse_erfc_one_fifth = 0.9061938024368232 in
    let x = Float.log (Float.max Float.min_float (value /. median)) in
    let p10_log = -.Float.log (Float.max Float.min_float (p10 /. median)) in
    let standardized = x *. inverse_erfc_one_fifth /. p10_log in
    let complementary = (1. -. erf standardized) /. 2. in
    if value <= p10 then Float.max 0.9 (Float.min 1. complementary)
    else if value <= median then Float.max 0.5 (Float.min 0.8999999999999999 complementary)
    else Float.max 0. (Float.min 0.49999999999999994 complementary)

let two_decimals s = Float.round (s *. 100.) /. 100.

(* Lighthouse's mobile curves and weights for the five scored metrics. *)
type metric = {
  mid : string;
  acronym : string;
  mweight : float;
  p10 : float;
  median : float;
  value : S.metrics -> float;
  unit_ : [ `Ms | `Score ];
  mfix : string;
}

let metrics_table =
  [
    {
      mid = "first-contentful-paint"; acronym = "FCP"; mweight = 10.; p10 = 1800.; median = 3000.;
      value = (fun m -> m.fcp); unit_ = `Ms;
      mfix =
        "Make the first screen's path short: fewer and smaller render-blocking stylesheets and \
         scripts (critical CSS inline, the rest deferred), and a lighter HTML document.";
    };
    {
      mid = "largest-contentful-paint"; acronym = "LCP"; mweight = 25.; p10 = 2500.; median = 4000.;
      value = (fun m -> m.lcp); unit_ = `Ms;
      mfix =
        "Let the largest first-screen element arrive early: a smaller hero image in a modern format \
         at its displayed size, preloaded or with fetchpriority=high, never lazy; web fonts the \
         headline waits for preloaded or swapped.";
    };
    {
      mid = "total-blocking-time"; acronym = "TBT"; mweight = 30.; p10 = 200.; median = 600.;
      value = (fun m -> m.tbt); unit_ = `Ms;
      mfix =
        "Split long script work into short tasks, defer what the first screen does not need, and \
         stop loops that run on every frame without need.";
    };
    {
      mid = "cumulative-layout-shift"; acronym = "CLS"; mweight = 25.; p10 = 0.1; median = 0.25;
      value = (fun m -> m.cls); unit_ = `Score;
      mfix =
        "Give every image and embed a width and height (or an aspect-ratio), and let scripts add \
         content below the first screen or in reserved space, never above what is already shown.";
    };
    {
      mid = "speed-index"; acronym = "SI"; mweight = 10.; p10 = 3387.; median = 5800.;
      value = (fun m -> m.si); unit_ = `Ms;
      mfix =
        "Show the first screen sooner and all at once: the same as for the first paint, with its \
         images and fonts early.";
    };
  ]
[@@ocamlformat "disable"]

let metric_score m (x : metric) = two_decimals (log_normal ~p10:x.p10 ~median:x.median (x.value m))

let%test "metric scores: Lighthouse 13.7's own value and score pairs, on its mobile curves" =
  let lcp = log_normal ~p10:2500. ~median:4000. and fcp = log_normal ~p10:1800. ~median:3000. in
  List.for_all
    (fun (f, v, want) -> two_decimals (f v) = want)
    [
      (lcp, 2026.7, 0.97);
      (lcp, 2101.6, 0.96);
      (lcp, 1952.1, 0.97);
      (lcp, 1428.2, 1.);
      (fcp, 787.8, 1.);
      (fcp, 902.1, 1.);
      (* At the curve's anchors: 0.9 at p10, 0.5 at the median. *)
      (lcp, 2500., 0.9);
      (lcp, 4000., 0.5);
      (fcp, 3000., 0.5);
      (log_normal ~p10:200. ~median:600., 0., 1.);
    ]
