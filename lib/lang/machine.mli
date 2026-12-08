(** copy.machine (section 13): whether a text shares the measurable habits of generated prose, per
    window of about {!window_words} words. 30 features: rhythm, punctuation and vocabulary counted
    in OCaml; the habits of the 8 language packs ({!Machine_lang}); predictability from the Rust
    engine ({!Lfm_native.Predict}): bits per byte alone and the bits saved by generic generated
    copy, current model output and human prose. Each paragraph is read once; passages are ranked by
    recounting. *)

val min_words : int
val window_words : int

type feature =
  | Sentence_burstiness
  | Paragraph_burstiness
  | Mean_sentence
  | Short_sentences
  | Mid_length_sentences
  | Long_sentences
  | One_sentence_paragraphs
  | Even_paragraphs
  | Commas
  | Semicolons
  | Parentheses
  | Colons
  | Questions
  | Dashes
  | Asides
  | Punctuation_entropy
  | Lexical_diversity
  | Word_length_spread
  | Opener_diversity
  | Repeated_trigrams
  | Top_word_share
  | Participles
  | Nominals
  | Person
  | Fillers
  | Habits
  | Bits
  | Generic_gain
  | Current_gain
  | Human_gain

val features : feature array
(** Every feature, in the order of every vector and every model. *)

val to_int : feature -> int
(** The feature's position in a vector. *)

val name : feature -> string
(** The name a fitted model records ([sentence-burstiness]). *)

val names : string array
(** The names, in order: what {!Machine_model.t} records to refuse a model fitted on others. *)

val language_specific : feature -> bool
(** Features that need the language's pack or references: left out for other languages. *)

val words : string -> string list

val measure : (string * string list) list -> ((string * float array * int) list list, string) result
(** For each text (its language, its paragraphs), each window's language, features and words: what
    the training tool fits on, with the code the rule runs. *)

val logits : Machine_model.t -> lang:string -> float array -> float array
(** A window's log-odds per profile, from its features: what the rule compares with the thresholds,
    and what the training tool calibrates them on. *)

val capped : feature -> bool
(** Features that count only above the human mean (fillers). *)

type signal = { feature : feature; detail : string; weight : float }

type estimate = {
  words : int;
  score : float;  (** 0 to 1: how strongly the text matches generated prose. *)
  likely : bool;
  signals : signal list;  (** Up to three, strongest first, from the window that matches most. *)
  strongest : int;  (** The first paragraph of that window. *)
  logits : float array;
  scored : bool;  (** False below {!min_words} words or without a fitted model. *)
}

type passage = { paragraph : int; contribution : float }
(** A paragraph, and how much its window's score drops without it. *)

type analysis = { estimate : estimate; passages : passage list }

val analyze :
  ?model:Machine_model.t option ->
  ?limit:int ->
  (string * string list) list ->
  (analysis list, string) result
(** Each text's estimate and, when it is likely, the [limit] (3) passages that carry it most. All
    texts in one call to each engine. [model] defaults to the fitted one; without one, every text is
    unscored. *)
