(** The paper's references (paper.md 5): BibTeX/BibLaTeX or CSL-JSON read into entries, and
    citations and a bibliography formatted by hayagriva in the CSL styles lfm ships
    (native/rust/src/bib.rs, native/rust/assets/csl), in the paper's language. Every entry becomes a
    CSL item; an arXiv preprint ([eprint] with [archivePrefix = arXiv], or Google Scholar's
    [journal = {arXiv preprint arXiv:…}]) becomes an [article] numbered [arXiv:<id>], published by
    arXiv, with arXiv's DOI when it has none. *)

type source = Bibtex | Csl_json

type name = { family : string; given : string }
(** A literal (corporate) name is its [family], with [given] empty. *)

type entry = {
  key : string;
  kind : string;
      (** The CSL type: [article-journal], [book], [chapter], [paper-conference], [article]
          (preprints), [thesis], [report], [webpage], … *)
  title : string option;
  authors : name list;
  editors : name list;
  year : int option;
  container : string option;  (** journal, proceedings or book title *)
  volume : string option;
  issue : string option;
  pages : string option;  (** [207-217] *)
  doi : string option;  (** bare, without [https://doi.org/] *)
  url : string option;
  arxiv : string option;  (** [1810.04805] *)
  publisher : string option;
  fields : (string * string) list;
      (** The source's own fields, verbatim (BibTeX names lowercased; CSL-JSON strings and numbers)
      *)
  line : int;  (** where the entry starts, 1-based *)
  column : int;
}

type library = {
  source : source;
  text : string;
  entries : entry list;
  problems : Engine.problem list;
      (** What could not be read, at its line and column (with the [~file] given to {!read}). A
          BibTeX syntax error stops the reading: no entries then. *)
}

val read : ?file:string -> source -> string -> (library, string) result
(** [Error] only when the engine failed. *)

type style =
  | Apa
  | Ieee
  | Vancouver
  | Chicago
  | Nature  (** APA 7; IEEE; NLM/Vancouver (citation-sequence); Chicago 18 author-date; Nature. *)

val style_of_string : string -> style option
(** [lfm.json]'s [deliverables.paper.style]: [apa], [ieee], [vancouver], [chicago], [nature]. *)

val attribution : string
(** The credit the CSL styles' and locales' licence asks for, in one line
    (native/rust/assets/csl/SOURCES.md). *)

type mode =
  | Normal  (** [[@key]]: (Smith & Lee, 2021), [3] *)
  | Narrative  (** [@key] in running text: Smith and Lee (2021) *)
  | Suppress_author  (** [[-@key]]: (2021) *)

type cite = { key : string; locator : string option; mode : mode }
(** [locator] as written after the key: [p. 12], [pp. 3-5], [chap. 2], [sec. 4], [fig. 3], [12] (a
    page). *)

type citation = { html : string; text : string }
(** In HTML ([<sup>] for superscript styles, [<i>]) and as plain text. *)

type reference = {
  key : string;
  label : string;  (** "[1]", "1." in numbered styles, as HTML; empty in author-date styles *)
  html : string;
      (** The entry: [<i>], [<b>], [<sup>], [<sub>], small caps as a span, DOIs and URLs as [<a>]
          ([https://doi.org/…]); all text escaped. *)
}

type formatted = {
  locale : string;  (** the CSL locale the terms are in, as chosen for the language *)
  citations : citation list;  (** one per group, in order; empty for a group of unknown keys *)
  bibliography : reference list;  (** the cited entries, in the style's order *)
  missing : string list;  (** cited keys with no entry, in order of first citation *)
}

val format :
  style:style -> language:string -> library -> cite list list -> (formatted, string) result
(** [format ~style ~language library groups]: each group is one citation ([[@a; @b, p. 4]]), in the
    order they appear in the paper. [language] is the paper's ([de], [de-AT], [en-GB]): the CSL
    locale of that language, the language's first otherwise (de-DE, fr-FR, es-ES, it-IT, nl-NL,
    pt-PT, en-US), en-US for languages lfm has no locale for. *)
