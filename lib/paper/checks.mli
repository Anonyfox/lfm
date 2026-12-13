(** The checks on a paper's text (rewrite/paper.md 6.2–6.4): its kind's sections in order and its
    statements, cross-references and captions, the writing conventions, what a reader must never
    read, the characters its faces draw and copy.machine. Files (figures, data) are the
    deliverable's. *)

type slot = { name : string; names : string list  (** Folded, every language lfm writes in. *) }

val outline : Plan.kind -> slot list * slot list
(** The kind's level-one sections in order, required, and those that may follow them (a conclusion).
*)

val back_matter : Plan.kind -> slot list
(** The statements the kind requires anywhere in the paper: data availability, funding, conflicts of
    interest (empirical and systematic review), registration (systematic review). *)

val structure :
  kind:Plan.kind option ->
  file:string ->
  Lfm_lang.Markdown.Paper.t ->
  Front.t ->
  Numbering.t ->
  Lfm_base.Diagnostic.t list
(** [paper.structure] errors: the front matter's ({!Front.check}), a required section missing or out
    of order, a PRISMA 2020 subsection of a systematic review's Methods or Results missing, a
    whitepaper's methodology appendix missing, a statement missing. *)

val thousands : int -> string
(** 3000 as "3,000". *)

val length :
  plan:Plan.t ->
  file:string ->
  concept:string ->
  Lfm_lang.Markdown.Paper.t ->
  Numbering.t ->
  Lfm_base.Diagnostic.t list
(** [paper.structure] warnings: a body (paragraphs and notes before the appendix, past the abstract)
    shorter than {!Plan.min_words}, fewer cited references than {!Plan.min_references}, an Outline
    row without its section (at the concept's row), and a section whose words stray from its row's
    by more than {!Plan.tolerance}. *)

val figures : file:string -> Lfm_lang.Markdown.Paper.t -> Numbering.t -> Lfm_base.Diagnostic.t list
(** [paper.figures] errors: a label defined twice, a cross-reference to no label, a figure, table or
    labelled equation never called out or appearing before its first callout, a figure or table
    without a caption or a label. *)

val writing :
  lang:string ->
  style:Lfm_native.Bib.style ->
  file:string ->
  Lfm_lang.Markdown.Paper.t ->
  Lfm_base.Diagnostic.t list
(** [paper.writing] warnings: abbreviations used before their definition or never defined;
    statistics as APA 7 writes them (in APA: no leading zero on p, r and R², exact p, confidence
    intervals in brackets; in any style p = .000 as p < .001); the excess vocabulary of
    chatbot-written papers (English); claims of what studies show without a citation in the
    introduction and discussion. *)

val texts : Lfm_lang.Markdown.Paper.t -> Front.t -> (int * string * bool) list
(** Every text a reader reads, with its line and whether it is set in the heading face: the title
    block and every block. *)

val meta :
  lang:string -> file:string -> Lfm_lang.Markdown.Paper.t -> Front.t -> Lfm_base.Diagnostic.t list
(** [deliver.meta] on every text: AI named (unless the title or keywords make it the subject), how
    the paper was made, disclaimers, drafting leftovers. Hedging that states uncertainty stays. *)

val coverage :
  file:string ->
  text:Lfm_office.Sfnt.face option ->
  heading:Lfm_office.Sfnt.face option ->
  Lfm_lang.Markdown.Paper.t ->
  Front.t ->
  Lfm_base.Diagnostic.t list
(** [paper.faces]: each character a family does not draw, once, at the first line it is on. *)

val machine :
  ?model:Lfm_lang.Machine_model.t option ->
  lang:string ->
  file:string ->
  Lfm_lang.Markdown.Paper.t ->
  Lfm_base.Diagnostic.t list
(** copy.machine on the paper's paragraphs, as on a nonfiction book's chapters: a [paper.writing]
    warning at the passage that reads most like generated prose. *)
