(** The concept.md of a set of office files (documents, decks: rewrite/document.md 3.1, deck.md 3):
    the buyer and who it is not for, the promise, one table row per file with its job and, when not
    every language has it, its languages, and the Look.

    {v
    # <Files>: <product name>
    ## Buyer      who uses them, and a "Not for:" line
    ## Promise
    ## <Files>    | <File> | Job | Languages |, one row per file name; Languages optional
    ## Look       Text font:, Heading font:, Accent:, and the typesetting it decides
    ## Changelog  (optional)
    v} *)

type kind = {
  files : string;  (** The section, the heading's word and the plural findings use: "Documents". *)
  file : string;  (** The column and the singular: "Document". *)
  example : string;  (** A sample Markdown file stem. *)
  translate : string;  (** The instruction to translate a missing file. *)
  not_for : string;  (** The fix for a Buyer without "Not for:". *)
  job : string;  (** The fix for a row without a job. *)
  unused : (string * string) list;
      (** Look lines this kind does not set, each with why: reported where they are written. *)
}

type planned = {
  key : string;
  job : string;
  langs : string list;  (** The languages it is written in; [[]] for all. *)
  line : int;
}

type t = {
  name : string;
  buyer : string;
  promise : string;
  planned : planned list;
  look : Theme.look;
  look_line : int;  (** The Look heading's line; 1 when absent. *)
}

val file : string
(** [concept.md] *)

val read : kind -> string -> t * (int * string * string) list
(** The plan and its problems, each (line, message, fix): the format, the Buyer's "Not for:", the
    table, the Look's lines. *)
