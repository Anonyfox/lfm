(** How a text's sentences hang together (the reader model, rewrite/storytelling.md §4.1): lexical
    links between neighbouring sentences, restated sentences, and the density of connectives and
    restating phrases. Counts only: what is too little or too much is decided against human text of
    the same kind, by the rules that read these. *)

type passage = {
  first : int;  (** The paragraph it starts in, counted from 0. *)
  words : int;
  content : int;
  echoes : int;  (** As {!t.echoes}, inside this passage. *)
  step : float option;  (** How far its meaning moved from the passage before (1 - cosine). *)
  rated : int;  (** Content words with a vector, which its ratings average. *)
  ratings : (Norms.scale * float) list;
      (** Its content words' mean predicted rating on each {!Norms.scale}; empty when none has a
          vector. *)
}
(** About 250 words of running text, from a sentence's start to a sentence's end. *)

type t = {
  sentences : int;
  words : int;
  pairs : int;  (** Neighbouring sentence pairs inside a paragraph. *)
  linked : int;  (** Pairs sharing a content word (by its first five letters). *)
  pronoun_linked : int;  (** Pairs not linked by a word whose second sentence holds a pronoun. *)
  longest_gap : int;  (** The longest run of pairs linked by neither. *)
  restated : int;  (** Sentence pairs up to five apart that share half their content words. *)
  content : int;  (** Content words: not function words or pronouns, three letters or more. *)
  echoes : int;
      (** Content words whose first five letters appeared among the 25 words before them, in the
          same paragraph: local lexical continuity, independent of sentence length. *)
  similar : float list;
      (** For each neighbouring pair inside a paragraph whose sentences both have meaning vectors:
          how close their meanings are ({!Vectors.cosine}). *)
  passages : passage list;
      (** The text in passages of about 250 words; their steps are its semantic speed (Toubia,
          Berger and Eliashberg 2021). *)
  connectives : (Classes.kind * int) list;
      (** Causal, contrast, temporal, additive, consequence. *)
  restating : int;  (** Restating phrases ("in other words", "das heißt"). *)
}

val measure : lang:string -> string list -> t
(** The counts for a text given as its paragraphs. *)
