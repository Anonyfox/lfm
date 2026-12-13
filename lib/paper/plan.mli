(** deliverables/paper/concept.md (rewrite/paper.md 3): the argument and the evidence, not a buyer.

    {v
    # Paper: <working title>
    ## Thesis     the claim the paper argues, one paragraph
    ## Kind       empirical | review | systematic-review | position | whitepaper
    ## Outline    | Section | Argument | Words |, one row per section in order
    ## Evidence   the data and the sources the claims rest on
    ## Look       Text font:, Heading font:, Accent:, the document's Look lines
    ## Changelog  (optional)
    v} *)

type kind = Empirical | Review | Systematic_review | Position | Whitepaper

val kinds : (string * kind) list
(** Each kind by the word the concept writes. *)

val kind_name : kind -> string

type section = { title : string; argument : string; words : int; line : int }

type t = {
  name : string;  (** The working title. *)
  thesis : string;
  kind : kind option;  (** [None] when missing or unknown. *)
  outline : section list;
  evidence : string;
  look : Lfm_office.Theme.look;
  look_line : int;  (** The Look heading's line; 1 when absent. *)
}

val file : string
(** [concept.md] *)

val read : string -> t * (int * string * string) list
(** The plan and its problems, each (line, message, fix), in line order. *)

val words : t -> int
(** The words the outline plans in all. *)
