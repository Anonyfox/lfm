(** [lfm paper cite] (rewrite/paper.md 8): a work's record fetched from its registry (Crossref for a
    DOI, arXiv's API for an arXiv id, OpenAlex as the fallback and for retractions), written to
    references.bib under a generated key and to references.lock. The only network access lfm's paper
    makes; the HTTP path is a function, so everything else is tested offline. *)

type id =
  | Doi of string
  | Arxiv of string  (** A DOI lowercase; an arXiv id without its version. *)

val identify : string -> (id, string) result
(** A DOI ([10.1038/nature14539], [doi:…], [https://doi.org/…]), an arXiv id ([1706.03762],
    [arXiv:1706.03762v7], [hep-th/9901001], [https://arxiv.org/abs/…], arXiv's DOIs
    [10.48550/arXiv.…]); [Error] says what lfm takes. *)

type work = {
  source : string;  (** [crossref], [arxiv] or [openalex] *)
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

val bibtex : key:string -> work -> string
(** The entry, ending in a newline. *)

val record : key:string -> fetched:string -> work -> Lock.record

type error =
  | Unknown of string  (** Not an identifier lfm reads: what was given. *)
  | Not_found of string  (** The registry has no such work: its URL. *)
  | Offline of string  (** No answer: why. *)
  | Broken of string  (** The paper's files cannot be read or the answer not understood. *)
  | Retracted of work  (** The work was retracted: nothing is written. *)

type fetch = string -> (string, [ `Status of int | `Failed of string ]) result
(** A URL's body. *)

val http : fetch
(** Over the network, with lfm's own user agent and nothing about who runs it. *)

val fetch_work : fetch -> id -> (work, error) result
(** The work: Crossref, else OpenAlex, for a DOI, with OpenAlex asked whether it was retracted;
    arXiv's API for an arXiv id. *)

type outcome = {
  cite_key : string;
  added : bool;  (** [false] when references.bib already had the work: its key is returned. *)
  bib : string;  (** The files written, as paths. *)
  lock : string;
  work : work;
}

val run : fetch:fetch -> today:string -> dir:string -> string -> (outcome, error) result
(** [run ~fetch ~today ~dir id]: fetch the work, append its entry to [dir]/references.bib (created
    when missing) and its record to [dir]/references.lock. A work already in the file keeps its key;
    its record is refreshed. A retracted work is not written. [today] is YYYY-MM-DD. *)
