(** [lfm paper cite] (rewrite/paper.md 8): a work's record fetched from its registry (Crossref for a
    DOI, arXiv's API for an arXiv id, OpenAlex as the fallback and for retractions), written to
    references.bib under a generated key and to references.lock. The only network access lfm's paper
    makes; the HTTP path is a function, so everything else is tested offline. *)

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

val http : fetch
(** Over the network, with lfm's own user agent and nothing about who runs it. *)

val crossref_url : string -> string
(** Where a DOI's record is asked for. *)

val fetch_work : ?supply:supply -> fetch -> id -> (work, error) result
(** The work: Crossref, else OpenAlex, for a DOI, with OpenAlex asked whether it was retracted;
    arXiv's API for an arXiv id; Open Library for an ISBN; the document itself for an address. *)

type outcome = {
  cite_key : string;
  added : bool;  (** [false] when references.bib already had the work: its key is returned. *)
  bib : string;  (** The files written, as paths. *)
  lock : string;
  work : work;
}

val run :
  ?supply:supply ->
  ?locked:((unit -> (outcome, error) result) -> (outcome, error) result) ->
  fetch:fetch ->
  today:string ->
  dir:string ->
  string ->
  (outcome, error) result
(** [run ~fetch ~today ~dir id]: fetch the work, append its entry to [dir]/references.bib (created
    when missing) and its record to [dir]/references.lock. A work already in the file keeps its key;
    its record is refreshed. A retracted work is not written. [today] is YYYY-MM-DD. The work is
    fetched first; reading, merging and writing the two files runs inside [locked] (the caller's
    exclusive lock on the folder), so runs at once all land. *)
