(** What the shop guides say of the Google masters buyers copy, as things are: no guide promises a
    copy link that does not exist yet. *)

val note : app:Google.app -> ext:string -> noun:string -> linked:int -> total:int -> string
(** For [total] files ([noun]: "documents", "decks") of which [linked] have a master; [ext]: the
    file type buyers upload themselves without one ([.docx]). *)

val decide : app:Google.app -> ext:string -> key:string -> example:string -> string
(** The README's one-time step: making the masters and naming them under [key]
    ([deliverables.document.docs]) as [example] (["<language>/<document>"]). *)
