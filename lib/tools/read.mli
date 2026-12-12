(** [lfm tools read] (rewrite/storytelling.md): the reader model on prose files, URLs or stdin. Each
    text's continuity, pace and signposting, set against the range of human text of the same kind
    (fiction, or prose such as copy and nonfiction) and language, with the passages to redraft. *)

val run : ?par:Lfm_par.t -> ?lang:string -> kind:Lfm_lang.Reader.kind -> string list -> Tool.t
(** Each input's measures. A measure past the human range in the direction that harms reading is a
    [tools.read] warning at its passage; inputs that cannot be read are [tools.input] errors. *)
