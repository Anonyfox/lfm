(** deliverables/document/concept.md (rewrite/document.md 3.1): the buyer, the promise, the
    documents and their jobs, the Look.

    {v
    # Documents: <product name>
    ## Buyer      who fills these in, and a "Not for:" line
    ## Promise
    ## Documents  | Document | Job | Languages |, one row per document file name;
                  Languages (optional) lists the languages a document is in when not all
    ## Look       Text font:, Heading font:, Accent:, and the typesetting it decides
    ## Changelog  (optional)
    v} *)

type planned = Lfm_office.Plan.planned = {
  key : string;
  job : string;
  langs : string list;  (** The languages it is written in; [[]] for all. *)
  line : int;
}

type t = Lfm_office.Plan.t = {
  name : string;
  buyer : string;
  promise : string;
  planned : planned list;
  look : Lfm_office.Theme.look;
  look_line : int;  (** The Look heading's line; 1 when absent. *)
}

val file : string
(** [concept.md] *)

val kind : Lfm_office.Plan.kind

val read : string -> t * (int * string * string) list
(** The plan and its problems, each (line, message, fix): the format, the Buyer's "Not for:", the
    Documents table, and the Look's lines. *)
