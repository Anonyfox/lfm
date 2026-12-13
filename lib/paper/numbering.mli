(** A paper's numbers (rewrite/paper.md 4): sections 1, 1.1, 1.1.1 ([{-}] unnumbered, as is a
    subsection before the first section: no 0.1; appendices lettered A, A.1 after
    [# Appendix {#appendix}]); figures, tables and labelled equations numbered in order of first
    callout, then of appearance; footnotes by their first reference; callouts written as "Fig. 2",
    "Table 1", "Eq. (3)", "Section 4" in the paper's language; and citations formatted by
    {!Lfm_native.Bib.format} in the configured style, with the reference list. *)

module P = Lfm_lang.Markdown.Paper

(** {1 The language's words} *)

type words = {
  fig : string * string;  (** In a callout, one and several: "Fig.", "Figs." *)
  table : string * string;
  eq : string * string;
  section : string * string;
  appendix : string * string;
  and_ : string;
  figure : string;  (** A caption's label: "Figure". *)
  figure_short : string;  (** IEEE's caption label: "Fig." *)
  table_label : string;
  abstract : string;
  summary : string;  (** A whitepaper's executive summary. *)
  keywords : string;
  references : string;
  appendix_title : string;
  corresponding : string;
  version : string;
  download_pdf : string;  (** The download page's labels. *)
  download_html : string;
  download_bib : string;
  pages_word : string;  (** [pages], after a count. *)
}

val words : string -> words
(** English, German, French and Spanish by the tag's first subtag; English otherwise. *)

(** {1 Numbers} *)

type t = {
  sections : (int * string) list;  (** Each heading's line and its number, [""] unnumbered. *)
  labels : (string * (P.ref_kind * string * int)) list;
      (** Each label defined: its kind, number ("2", "1.1", "A") and line. *)
  duplicates : (string * int) list;  (** A label defined again, at the line of the second. *)
  unlabelled : (int * string) list;
      (** Figures and tables without a label: their block line and number. *)
  first_callout : (string * int) list;
      (** Each label called out, and the line of its first callout. *)
  notes : (string * int) list;  (** Footnote labels by number, from 1. *)
  appendix : int option;  (** The line of [# Appendix {#appendix}]. *)
  abstract_section : int option;
      (** The line of a leading Abstract (or Executive summary) heading: the title block takes it
          (unless the front matter has an abstract), the body never repeats it. *)
}

val make : ?summary:bool -> P.t -> t
(** [summary]: a whitepaper, whose leading section is its executive summary. *)

val number : t -> string -> string option
(** A label's number. *)

val block_number : t -> int -> string option
(** The number of the figure, table, labelled equation or heading at a block line. *)

type segment = Plain of string | Num of string * string  (** label, number *)

val callout : words -> t -> (P.ref_kind * string) list -> segment list
(** A cross-reference as written: "Fig. 2", "Figs. 2 and 3", "Eq. (3)", "Section 1.2" and "Appendix
    A"; a label without a number shows "??". *)

(** {1 Citations} *)

type cited = {
  citations : ((P.cite list * bool * int) * Lfm_native.Bib.citation) list;
      (** Each citation as written (items, narrative, line), formatted. *)
  bibliography : Lfm_native.Bib.reference list;
  error : string option;  (** Why nothing was formatted: the engine failed. *)
}

val cite :
  style:Lfm_native.Bib.style -> language:string -> Lfm_native.Bib.library option -> P.t -> cited
(** Every citation of the paper in order, formatted in one call. Without a library none is. *)

val citation : cited -> P.cite list -> bool -> int -> Lfm_native.Bib.citation option
