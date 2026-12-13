(** [book.meta]: {!Lfm_lang.Leak} on what a book's reader meets, in its chapters, matter, title,
    author, cover and Notice. *)

val about_ai : lang:string -> Plan.t -> bool
(** AI is the book's subject: the Promise, a Cast line or a Canon fact names it. *)

val findings : file:string -> what:string -> Lfm_lang.Leak.hit list -> Lfm_base.Diagnostic.t list
(** [book.meta] errors for the first three hits in [file]; [what] starts the message: "The chapter",
    "The cover". *)
