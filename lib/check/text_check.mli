(** [lfm check] on a text file (section 7): the copy rules (the shared engine, the tells,
    placeholders, triplet endings, copy.machine) on its prose, each finding at the line its block
    starts on. [lang] is the file's language; without it, German or English is told by function
    words, and other languages are read with copy.machine's language-agnostic features only. *)

val check : file:string -> ?lang:string -> Lfm_lang.Prose.block list -> Lfm_base.Diagnostic.t list
