(** [deliver.meta] on a product's own texts ({!Lfm_lang.Leak}): the cells, notes and rows of a
    workbook, the pages of a printable. *)

val findings :
  lang:string ->
  ?about_ai:bool ->
  what:string ->
  (Lfm_base.Diagnostic.location * string) list ->
  Lfm_base.Diagnostic.t list
(** Errors for the first five texts a buyer must never read, each at its own location; [what] starts
    the message ("The workbook"). [about_ai]: AI is the product's subject, so naming it is fine;
    saying how it was made never is. *)
