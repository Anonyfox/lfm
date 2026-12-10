(** The printable dialect's functions (6.6) as a template calls them: [range] and the five seeded
    generators, in the printable's language. One table serves every edition of a build, so a puzzle
    called on its page and on its answer page is made once. *)

val make : lang:string -> Lfm_tmpl.Func.t list
