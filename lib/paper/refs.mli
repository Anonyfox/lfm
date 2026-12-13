(** references.bib as the checks read it (rewrite/paper.md 6.1): entries, their keys, types and
    fields, and the reference checks over a parsed paper and its lock. A small reader of its own:
    formatting references is the native formatter's job. *)

type entry = {
  key : string;
  typ : string;  (** Lowercase: [article], [inproceedings], … *)
  fields : (string * string * int) list;
      (** Lowercase name, value as written without its outer braces or quotes, line. *)
  line : int;  (** The line of its [@]. *)
}

type problem = { line : int; message : string; hint : string }

val parse : string -> entry list * problem list
(** Every entry in file order ([@string] macros expanded, [@comment] and [@preamble] skipped), and
    what is wrong: an entry without a key or not closed, a field without a value, a key used twice.
    Never raises; every line is in the file. *)

val field : entry -> string -> string option
(** A field's value as written. *)

val text : string -> string
(** A value as text: braces dropped, LaTeX accents and escaped characters as the characters they
    stand for, white space collapsed. *)

val title : entry -> string

val year : entry -> int
(** [year], else the first four digits of [date]; 0 when neither. *)

val doi : entry -> string
(** Lowercase, without a [https://doi.org/] or [doi:] prefix; [""] when none. *)

val isbn : entry -> string
(** [isbn] as digits (and a final X); [""] when none. *)

val url : entry -> string
(** [url] as written; [""] when none. *)

val arxiv : entry -> string
(** [eprint] with [archiveprefix] or [eprinttype] arXiv, without a version; [""] when none. *)

val authors : entry -> Lock.author list
(** [author], else [editor], split on [and] outside braces: "Family, Given" or "Given Family"; a
    braced name whole. *)

val fold : string -> string
(** For comparison: lowercase, accents dropped, only letters and digits, words single-spaced. *)

val missing : entry -> string list
(** The fields its type requires that it lacks, each named as one may write it: journal or
    journaltitle. *)

type finding = { file : string; line : int; message : string; fix : string }

val check :
  paper:Lfm_lang.Markdown.Paper.t ->
  paper_file:string ->
  bib:entry list ->
  bib_file:string ->
  lock:Lock.record list ->
  finding list
(** The reference checks, all errors: every citation names an entry; every entry is cited; every
    cited entry has a record whose folded title, first author's family name and year match it; none
    is retracted; every entry has the fields its type requires. In line order per file. *)
