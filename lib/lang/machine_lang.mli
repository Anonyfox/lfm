(** The language packs of copy.machine (section 13): per language, the words and patterns behind its
    language-specific features. Drafted from the literature and checked by native-language review;
    the model weighs each from data. Patterns are Rust regex syntax, lowercase, and fold to ASCII
    ({!Fold}). *)

type t = {
  fillers : string list;  (** Filler and hedge words, counted per 1,000 words. *)
  habits : string;
      (** Words and phrases generated prose overuses ({!Tells.t.habits}), as one pattern. *)
  gaps : string;  (** Contrast reveals ("it's not X, it's Y"), as one pattern. *)
  negation : string list;
      (** Negations: a sentence with one, followed by a [correction], is a reframe. *)
  correction : string list;  (** How the sentence after a negation starts when it reframes. *)
  participle : string;  (** Participle clauses, as one pattern. *)
  nominal : string list;  (** Suffixes of nominal style. *)
  person : string list;  (** Words that address or speak as a person. *)
}

val find : string -> t option
(** A language's pack, by its two-letter code. *)
