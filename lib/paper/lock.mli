(** references.lock (rewrite/paper.md 3, 8): the registry record [lfm paper cite] fetched for each
    BibTeX key, as JSON. Compile reads it and never fetches: a reference is verified when its entry
    matches its record. *)

type author = { family : string; given : string }

type record = {
  key : string;  (** The BibTeX key it was written under. *)
  source : string;  (** [crossref], [arxiv], [openalex], [openlibrary] or [web]. *)
  doi : string;  (** Lowercase, without [https://doi.org/]; [""] when none. *)
  arxiv : string;  (** The arXiv id without version; [""] when none. *)
  title : string;
  authors : author list;
  year : int;  (** 0 when the registry gives none. *)
  container : string;  (** The journal, proceedings or book it appeared in. *)
  typ : string;  (** The BibTeX type written: article, inproceedings, book, misc, … *)
  retracted : bool;
  fetched : string;  (** The day it was fetched, YYYY-MM-DD. *)
  url : string;  (** A report's or web page's address, as fetched; [""] for registry works. *)
  isbn : string;  (** A book's ISBN-13 from Open Library; [""] otherwise. *)
  sha256 : string;  (** Of the bytes fetched from [url], hex; [""] for registry works. *)
  supplied : string list;
      (** Fields the fetched document did not state and [lfm paper cite] was given (title, year,
          author, publisher): recorded, not verified. *)
}

val file : string
(** [references.lock] *)

val parse : string -> (record list, string) result
(** The records of a lock file, in its order; [Error] says what is wrong with it. *)

val to_string : record list -> string
(** The lock file: one record a line, by key, so a diff shows each change on its own line. *)

val find :
  ?url:string ->
  ?isbn:string ->
  record list ->
  key:string ->
  doi:string ->
  arxiv:string ->
  record option
(** The record for an entry: by key, else by DOI, arXiv id, ISBN or URL. *)

val add : record list -> record -> record list
(** The records with this one, replacing any of the same key. *)
