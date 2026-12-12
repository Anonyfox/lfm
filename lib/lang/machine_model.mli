(** The fitted model of copy.machine, written by the training tool (rewrite/train) with its corpus
    report. The types are what the tool writes; [fitted] is its last fit. *)

type profile = { weights : float array; bias : float }
(** One logistic profile over standardized features. *)

type baseline = {
  mean : float array;  (** Human writing in the language: each feature's mean … *)
  scale : float array;  (** … and spread, to standardize. *)
  human : float array;  (** The human median, for the explanations. *)
  threshold : float array;
      (** Per profile: the log-odds a window must exceed to count as likely ([infinity]: never). *)
  document : float array option;
      (** Per profile: the log-odds the mean over a text's windows must exceed; [None] where too few
          human documents calibrate it, and the window thresholds apply. *)
  refine : profile option array;  (** Per profile: the language's own refinement, if fitted. *)
}

type t = {
  features : string array;  (** The names, in order: a model fitted on other features is refused. *)
  full : profile array;  (** Per profile ([older], [current]): every feature. *)
  agnostic : profile array;  (** Per profile: without the language-specific features. *)
  langs : (string * baseline) list;  (** Each known language, and ["other"]. *)
}

val fitted : t option
(** The model the rule runs; [None] until a fit exists, and the estimate is silent. *)
