(** One document of one language (rewrite/document.md 3.2): its front matter and its blocks in the
    office profile of {!Lfm_lang.Markdown}. *)

type t = {
  key : string;  (** The file name without [.md]. *)
  lang : string;
  file : string;  (** As findings name it. *)
  title : string;
  pages : int;  (** The pages it must print on; 0 when it may grow. *)
  ceremonial : bool;  (** Programs, invitations, certificates: centered text allowed. *)
  cover : bool;  (** The first page carries no header or footer. *)
  header : string;
  footer : string;  (** As written: [{page}], [{pages}], [none]. *)
  blocks : Lfm_lang.Markdown.block list;
}

val directives : string list
(** The [:::] blocks a document may hold. *)

val read : key:string -> lang:string -> file:string -> string -> t * Lfm_lang.Markdown.problem list
(** A document and its problems in line order: the parser's, the front matter's (unknown keys, a
    pages count that is none, unknown kinds, no title) and centered text outside ceremonial
    documents. *)

val footer_text : t -> string
(** The footer it prints: none for [none] or a one-page document, as written, else
    [{page} / {pages}]. *)

val walk : (Lfm_lang.Markdown.block -> unit) -> Lfm_lang.Markdown.block list -> unit
(** Every block, boxes and columns entered. *)

val texts : t -> (int * string) list
(** Every text a buyer reads, with its block's line. *)

val fields : t -> int
(** The fields the buyer replaces. *)
