(** The fitted model of design.machine, written by the training tool (rewrite/train/design_train.ml)
    with its corpus report (rewrite/train/design-report.md). [fitted] is its last fit. *)

type t = {
  features : string array;
      (** The names, in order: a model fitted on other features ({!Design_features.names}) is
          refused. *)
  mean : float array;  (** Human pages: each feature's mean … *)
  scale : float array;  (** … and spread, to standardize. *)
  human : float array;  (** The human median, for the explanations. *)
  weights : float array;
  bias : float;
  threshold : float;
      (** The log-odds a page must exceed to count as generated: at most 1 % of unseen human pages
          do. *)
}

val fitted : t option
(** [None] until a fit exists, and the estimate is silent. *)
