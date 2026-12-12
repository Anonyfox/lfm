(** Word ratings for any of the 8 languages, predicted from the shared word vectors by weights
    fitted on English human ratings: the Glasgow Norms (Scott et al. 2019: valence, arousal,
    dominance, concreteness, imageability, 1 to 9 or 1 to 7) and the Lancaster Sensorimotor Norms
    (Lynott et al. 2020: perceptual strength, 0 to 5), both CC BY 4.0. A word's predicted rating
    correlates with held-out human ratings at r 0.57 (perceptual) to 0.85 (concreteness); a passage
    averages many. *)

type scale = Valence | Arousal | Dominance | Concreteness | Imageability | Perceptual

val scales : scale list
val name : scale -> string

val fit : scale -> int * float
(** How many English words the weights were fitted on, and the cross-validated correlation. *)

val of_sum : scale -> float array -> int -> float
(** The mean rating of [n] words whose vectors sum to the array (unweighted, {!Vectors.dim} long).
*)

val word : lang:string -> scale -> string -> float option
(** One word's predicted rating; [None] without a vector. *)

val attribution : string
