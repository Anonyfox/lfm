(* The fitted model of copy.machine. [fitted] is written by the training tool (rewrite/train) with
   the corpus report; until a fit exists it is [None] and the estimate is silent. *)

type profile = { weights : float array; bias : float }

type baseline = {
  mean : float array;  (** Human writing in the language: each feature's mean … *)
  scale : float array;  (** … and spread, to standardize. *)
  human : float array;  (** The human median, for the explanations. *)
  threshold : float array;  (** Per profile: the score from which a window counts as likely. *)
  document : float array;
      (** Per profile: the log-odds threshold for the mean over a text's windows; 0 where not
          calibrated. *)
  refine : profile option array;  (** Per profile: the language's own refinement, if fitted. *)
}

type t = {
  features : string array;  (** The names, in order: a model fitted on other features is refused. *)
  full : profile array;  (** Per profile ([older], [current]): every feature. *)
  agnostic : profile array;  (** Per profile: without the language-specific features. *)
  langs : (string * baseline) list;  (** Each known language, and ["other"]. *)
}

let fitted : t option = None
