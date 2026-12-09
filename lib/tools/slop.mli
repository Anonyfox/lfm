(** [lfm tools slop] (rewrite/tools.md): whether prose shares the habits of generated text
    (copy.machine), for Markdown, text and HTML files, URLs and stdin, with the signals and passages
    that weigh most and the stock phrases the copy rules find. *)

val run : ?lang:string -> ?max:int -> string list -> Tool.t
(** Each input's estimate. A text flags at its language's threshold (50 on the shown scale), or at
    [max]; each flagged text is a [tools.slop] error at its strongest passage. Inputs that cannot be
    read are [tools.input] errors; the others are read anyway. *)

val thousands : int -> string
(** 1,240: a count as people read it. *)
