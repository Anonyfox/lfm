(* The fitted model of design.machine. [fitted] is written by the training tool
   (rewrite/train/design_train.ml) with the corpus report; until a fit exists it is [None]. *)

type t = {
  features : string array;
  mean : float array;
  scale : float array;
  human : float array;
  weights : float array;
  bias : float;
  threshold : float;
}

let fitted : t option = None
