(** [lfm paper cite] (rewrite/paper.md 8) prepares the bibliography entry and registry record. The
    command supplies the fetch function and writes the result under the page lock. *)

type id =
  | Doi of string
  | Arxiv of string  (** A DOI lowercase; an arXiv id without its version. *)
  | Isbn of string  (** As ISBN-13, digits only. *)
  | Url of string  (** A report's, standard's or web page's http(s) address. *)

val identify : string -> (id, string) result
(** A DOI ([10.1038/nature14539], [doi:…], [https://doi.org/…]), an arXiv id ([1706.03762],
    [arXiv:1706.03762v7], [hep-th/9901001], [https://arxiv.org/abs/…], arXiv's DOIs
    [10.48550/arXiv.…]), an ISBN-10 or ISBN-13 with a right check digit ([isbn:…] allowed), any
    other http(s) address; [Error] says what lfm takes. *)

val isbn : string -> string option
(** An ISBN as ISBN-13 digits, when its check digit is right. *)

type work = {
  source : string;  (** [crossref], [arxiv], [openalex], [openlibrary] or [web] *)
  doi : string;
  arxiv : string;
  title : string;
  authors : Lock.author list;
  year : int;
  container : string;
  typ : string;  (** The BibTeX type. *)
  volume : string;
  issue : string;
  pages : string;
  publisher : string;
  url : string;
  retracted : bool;
  isbn : string;
  sha256 : string;  (** Of a fetched document's bytes; [""] for registry works. *)
  supplied : string list;  (** Fields given, not confirmed by the fetched document. *)
}

val of_crossref : string -> (work, string) result
(** A Crossref [/works/<doi>] answer. Retracted when [updated-by] or [update-to] names a retraction,
    withdrawal or removal, [relation] has [is-retracted-by], or the title says RETRACTED. *)

val of_arxiv : string -> (work, string) result
(** An arXiv API Atom answer; [Error] when it holds no entry. Withdrawn papers count as retracted.
*)

val of_openalex : string -> (work, string) result
(** An OpenAlex work; its [is_retracted]. *)

val key : existing:string list -> work -> string
(** [firstauthorYEARword]: the first author's family name and the title's first significant word in
    ASCII lowercase, the year between; [b], [c], … appended while [existing] has it. *)

val bibtex : ?urldate:string -> key:string -> work -> string
(** The entry, ending in a newline: a report as [@report] with its institution, a web page as
    [@online] with its organisation, both with [url] and [urldate] (the day fetched). *)

val record : key:string -> fetched:string -> work -> Lock.record

(** {1 Reports, standards, web pages and books} *)

type supply = {
  as_title : string option;
  as_year : int option;
  as_authors : string list;
      (** "Family, Given" a person; a name without a comma an organisation. *)
  as_publisher : string option;
}
(** What [lfm paper cite]'s [--title], [--year], [--author] and [--publisher] give for a document
    that does not state it. A given value wins; it is recorded as verified only where the document
    states it too, else as supplied. *)

val nothing : supply

val of_document : url:string -> supply:supply -> string -> (work, string list) result
(** A fetched report or page: a PDF's XMP and Info dictionary (deflated object streams read), or an
    HTML page's [citation_*], Dublin Core, Open Graph and JSON-LD metadata and its [<title>]. A PDF
    or a page that says it is a report is a report, any other page a web page; without a named
    author, the publisher (else the site's host) is the author. [Error] names what neither the
    document nor [supply] gives: [title], [year]. *)

val of_openlibrary : isbn:string -> names:string list -> string -> (work, string) result
(** An Open Library edition ([/isbn/<isbn>.json]) with its authors' names, fetched one by one. *)

type error =
  | Unknown of string  (** Not an identifier lfm reads: what was given. *)
  | Not_found of string  (** The registry has no such work: its URL. *)
  | Offline of string  (** No answer: why. *)
  | Broken of string  (** The paper's files cannot be read or the answer not understood. *)
  | Retracted of work  (** The work was retracted: nothing is written. *)
  | Incomplete of string * string list
      (** The document at the address states no title or year: the address and what is missing. *)

type fetch = string -> (string, [ `Status of int | `Failed of string ]) result
(** A URL's body. *)

val crossref_url : string -> string
(** Where a DOI's record is asked for. *)

val fetch_work : ?supply:supply -> fetch -> id -> (work, error) result
(** The work: Crossref, else OpenAlex, for a DOI, with OpenAlex asked whether it was retracted;
    arXiv's API for an arXiv id; Open Library for an ISBN; the document itself for an address. *)

type outcome = {
  bibliography : string option;  (** New bibliography bytes only for a newly cited work. *)
  lock_text : string;  (** The updated registry record file. *)
  cite_key : string;
  added : bool;  (** [false] when references.bib already had the work: its key is returned. *)
  bib : string;  (** Destination paths. *)
  lock : string;
  work : work;
}

val prepare :
  ?supply:supply ->
  fetch:fetch ->
  today:string ->
  dir:string ->
  string ->
  (unit -> (outcome, error) result, error) result
(** Fetch before locking. Under the page lock, invoke the returned merge to read the current
    bibliography and records, then write the two results before unlocking. *)
