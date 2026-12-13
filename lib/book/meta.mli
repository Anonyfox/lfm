(** [deliver.meta] on a book: {!Lfm_lang.Leak} on what a book's reader meets, in its chapters,
    matter, title, author, cover and Notice. *)

val about_ai : lang:string -> Plan.t -> bool
(** AI is the book's subject: the Promise, a Cast line or a Canon fact names it. *)

val findings : file:string -> what:string -> Lfm_lang.Leak.hit list -> Lfm_base.Diagnostic.t list
(** {!Lfm_deliver.Meta.hits} with the book's fixes: a disclaimer the subject needs goes in Notice:,
    how it was made in listing.md's AI section. [what] starts the message: "The chapter", "The
    cover". *)
