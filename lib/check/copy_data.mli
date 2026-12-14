(** The shared copy engine's rules and tells (section 13), with Go lfm's thresholds, reasons and
    fixes. A rule's pattern is built per language from the language packs ({!Lfm_lang.Pack}): the
    page language's sections, every language's for a language without a pack. *)

type words = string -> string list
(** A section of the language's pack ({!Lfm_lang.Pack.entries}). *)

(** What a rule finds. Patterns are Rust regex syntax, lowercase, matched folded to ASCII on
    normalised text ({!Lfm_lang.Fold}). *)
type kind =
  | Phrase of (words -> string)  (** Every match. *)
  | Unless of { pattern : words -> string; except : words -> string }
      (** Every match of [pattern] unless a match of [except] starts where it starts. *)
  | Sourced of (words -> string)  (** A match in a text that names no source. *)
  | Clauses of { pattern : words -> string; min : int }
      (** A sentence with at least [min] matches. *)
  | Dash  (** Em dashes used as breaks, in German copy. *)
  | Emoji  (** Every emoji ({!Lfm_base.Utf8.emoji}). *)
  | Duplicate  (** A long sentence said twice. *)
  | Rhythm  (** Six sentences in a row of nearly the same length. *)

type rule = {
  id : string;
  error : bool;
  kind : kind;
  reason : string;
  fix : string;
  examples : (string * string * string) list;
      (** [(language, text the rule must report, nearby text it must not)]: English first (German
          for a German rule), and for a rule that reads the packs one more language besides. *)
}

type tell = { min : int; pattern : string }
(** A tell (Lfm_lang.Tells): its pattern, reported from its [min]th use. *)

val rules : rule list
val tells : tell list
