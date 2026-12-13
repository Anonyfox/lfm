(** [document.package] (rewrite/document.md 7.1 and 7.2): a written .docx re-read as Word reads it.
    Every defect it finds is lfm's own.

    - every XML part against ECMA-376 transitional and Microsoft's extensions ({!Lfm_native.Xsd});
    - a content type for every part, and no override naming a part the package lacks;
    - relationship ids unique, every internal target present, and every [r:] attribute of a part
      (ids, embeds, links) naming one of its relationships;
    - every embedded face's key unlocking its part (the first bytes an sfnt header again);
    - ZIP entries of version 2.0 or later, dated, with no data descriptor. *)

val check : file:string -> string -> Lfm_base.Diagnostic.t list
(** [check ~file bytes]: the findings of one .docx, [file] as they name it; empty when Word opens it
    without repair. *)
