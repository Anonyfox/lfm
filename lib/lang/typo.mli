(** Typography by language, one table for every deliverable: the quotation marks the typographer
    sets in documents, decks, books and papers; the units a number keeps on its line; the relations
    that stay whole in running text. *)

type quotes = {
  ldq : string;  (** Opening double quote, with the space inside it where the language sets one. *)
  rdq : string;
  lsq : string;  (** Opening single quote: the quotation inside a quotation. *)
  rsq : string;
  apos : string;
  endash : string;
  emdash : string;
  ellipsis : string;
  laq : string;  (** [<<] typed as guillemets. *)
  raq : string;
}

val quotes : string -> quotes
(** The marks for a language tag, by the whole tag ([de-CH] sets guillemets), else its primary
    language (CLDR's delimiters: „…“ in German, «…» with narrow no-break spaces in French, «…» in
    Spanish and Italian, ”…” in Swedish), else English. *)

val units : string list
(** Units and currencies written after a number that must stay on its line: [5 kg], [12 €], [3 MB],
    [10 Uhr]. *)

val relations : string list
(** Relations between values in running text: [=], [<], [≤], [±], [≈], [×]. *)

val tie_relations : string -> string
(** No-break spaces around each relation between spaces: ["p < .001"], ["n = 15"] stay whole. *)
