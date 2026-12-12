(** The checks on written chapters (rewrite/book.md §5.2): each chapter against its row
    ([book.chapter]), the names the plan knows ([book.canon]), the plan's own wording
    ([book.bleed]), the reader model ([book.reader]) and, in nonfiction, its sources
    ([book.sources]). Milliseconds for a whole book. *)

type text = {
  row : Plan.row;
  path : string;  (** As findings name it. *)
  source : string;  (** The Markdown. *)
}

type result = {
  findings : Lfm_base.Diagnostic.t list;
  measures : (int * Lfm_lang.Reader.measure list) list;  (** Per chapter number. *)
  unknown : (string * int) list;
      (** Names the plan does not know, with how often they occur (three times or more). In German,
          where every noun is capitalised, they are listed here only, never reported. *)
}

val check :
  ?par:Lfm_par.t ->
  lang:string ->
  plan:Plan.t ->
  concept:string ->
  known:string list ->
  text list ->
  result
(** [concept] is concept.md's text, for [book.bleed]; [known] adds names beyond the plan's (the
    ledger's). *)

val talk : lang:string -> kind:Plan.kind -> string -> (int * string) list
(** [book.meta]: up to three sentences of a Markdown text that talk about the book instead of its
    subject (that AI wrote it, that it is not advice, that its people are fictional), with their
    lines. *)

val meta_fix : string
(** Where such a sentence belongs instead. *)

val words : string -> int
(** A chapter's words, as its target counts them: running prose, without headings' markup. *)

val first_heading : string -> (string * string) option
(** The first "# " heading's text, and its line. *)
