(** office.theme (rewrite/defaults.md 4): one rule for decks and documents, read from the theme lfm
    writes into every .pptx and .docx. *)

val theme : Lfm_base.Rule.t

val stock : Theme.t -> at:Lfm_base.Diagnostic.location -> Lfm_base.Diagnostic.t list
(** [office.theme] warnings for what the theme keeps of a default Office theme: an accent, ink or
    muted colour from the Office 2007–2010, 2013–2022 or 2023+ palette, and faces that are only
    Office's stock pair (Calibri with Cambria, Aptos) or only Arial and Times New Roman. *)
