(** An edition (rewrite/document.md 3): one language on one paper, the unit a buyer downloads as one
    ZIP. *)

type t = { key : string;  (** [en-letter], [de-a4] *) lang : string; paper : Lfm_office.Paper.t }

val make : lang:string -> Lfm_office.Paper.t -> t

val all : langs:string list -> papers:string list option -> t list
(** Every language (sorted) on its papers: [papers] for all of them when configured (unknown keys
    left out; the config check reports them), else {!Lfm_office.Paper.defaults} of the language. *)

val label : t -> string
(** [EN · US Letter]. *)
