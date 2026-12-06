(** The seo family: title, description, language, canonical, robots directives, headings and the
    main content. *)

val metadata : Lfm_base.Rule.t
val listing : Lfm_base.Rule.t
val indexability : Lfm_base.Rule.t
val snippets : Lfm_base.Rule.t
val headings : Lfm_base.Rule.t
val content : Lfm_base.Rule.t
val social : Lfm_base.Rule.t
val social_url : Lfm_base.Rule.t
val rules : Lfm_base.Rule.t list
val checks : Check.t list

val absent : Lfm_base.Diagnostic.t -> bool
(** A finding that says the page lacks content (no title, no main, no text…): what a client-rendered
    shell explains. *)
