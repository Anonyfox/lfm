(** A page's [copyBans], [copyRequires] and [copyAllow], read from its config into what the copy
    rules apply ({!Lfm_check.Page.copy}). An entry lfm cannot apply is a [copy.config] error at its
    key and is left out. *)

val read : Lfm_site.Config.t -> Lfm_check.Page.copy * Lfm_base.Diagnostic.t list
