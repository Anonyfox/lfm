(** The seo family: title, description, language, canonical, robots directives, headings and the
    main content. *)

val checks : Check.t list

val absent : Lfm_base.Diagnostic.t -> bool
(** A finding that says the page lacks content (no title, no main, no text…): what a client-rendered
    shell explains. *)
