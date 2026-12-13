(** The shared copy engine's rules and tells (section 13), as Go lfm shipped them. *)

type language =
  | Any
  | En
  | De  (** The copy a rule reads: any language, or English or German only. *)

(** What a rule finds. Patterns are Go RE2 syntax, matched case-insensitively on normalised text. *)
type kind =
  | Phrase of string  (** Every match. *)
  | Sourced of string  (** A match in a text that names no source. *)
  | Clauses of { pattern : string; min : int }  (** A sentence with at least [min] matches. *)
  | Dash  (** Em dashes used as breaks. *)
  | Emoji  (** Every emoji ({!Lfm_base.Utf8.emoji}). *)
  | Duplicate  (** A long sentence said twice. *)
  | Rhythm  (** Six sentences in a row of nearly the same length. *)

type rule = {
  id : string;
  language : language;
  error : bool;
  kind : kind;
  reason : string;
  fix : string;
  example : string;  (** Text the rule must report. *)
  quiet : string;  (** Nearby text it must not. *)
}

type tell = { min : int; pattern : string }
(** A tell (Lfm_lang.Tells): its pattern, reported from its [min]th use. *)

val rules : rule list
val tells : tell list
