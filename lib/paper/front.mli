(** paper.md's front matter (rewrite/paper.md 4): title, authors, keywords, abstract, as the paper
    states them, and the checks on them. *)

type author = {
  name : string;
  affiliation : string;
  orcid : string;  (** [0000-0002-1825-0097], as written; [""] when none. *)
  email : string;
  corresponding : bool;
  organization : bool;  (** An organisation, written as one name. *)
  line : int;
}

type t = {
  title : string;
  short_title : string;  (** For the running head; [""] when none. *)
  subtitle : string;
  authors : author list;
  date : string;
  version : string;
  keywords : string list;
  abstract : string;  (** From the front matter; [""] when the paper leads with a section. *)
  line : int;  (** The front matter's last line: where a missing setting is reported. *)
  lines : (string * int) list;  (** Each key's line. *)
}

val keys : string list
(** The keys a paper's front matter may hold. *)

val read : Lfm_lang.Markdown.Paper.t -> t * (int * string * string) list
(** The front matter and its source problems (paper.source), each (line, message, fix): unknown
    keys, no title, authors that are not a list of maps with a name, an ORCID with a wrong check
    digit, an email without an at sign, [corresponding] or [organization] other than true and false;
    and an author nobody named: placeholder text in a name or affiliation, a reserved or example
    address (example.*, *.invalid, *.test, test@…), ORCID's sample iD. *)

val orcid_ok : string -> bool
(** An ORCID iD: four groups of four digits (the last may end in X) whose ISO 7064 check digit is
    right; a [https://orcid.org/] prefix allowed. *)

val abstract : kind:Plan.kind option -> Lfm_lang.Markdown.Paper.t -> t -> (string * int) option
(** The abstract's text and line: the front matter's, else the paper's leading Abstract section
    (Executive summary for a whitepaper). *)

val check : kind:Plan.kind option -> Lfm_lang.Markdown.Paper.t -> t -> (int * string * string) list
(** The structure the front matter carries (paper.structure): the abstract's length (150 to 250
    words; a whitepaper's executive summary at most 300), 3 to 8 keywords, at least one author (a
    person or an organisation; an affiliation is optional), and a corresponding author with an email
    when any author gives an email or there are several authors. *)

val summary_names : Plan.kind option -> string list
(** The headings a leading abstract section may have, lowercase, in every language lfm writes:
    Abstract, Zusammenfassung, Résumé; a whitepaper's Executive summary too. *)
