(** [deliver.meta]: what a buyer or reader must never read ({!Lfm_lang.Leak}), as findings: AI named
    where it is not the subject, how the product was made, hedges and disclaimers, invented people
    declared, drafting leftovers. One way to report a hit for every deliverable; each kind may say
    how to fix it in its own words. *)

val cap : int
(** 5: the findings one file or one product's texts report, so a draft full of them is not a wall.
*)

val fix : Lfm_lang.Leak.kind -> string
(** How to fix a hit in a product's text. *)

val finding :
  ?fix:(Lfm_lang.Leak.kind -> string) ->
  at:Lfm_base.Diagnostic.location ->
  what:string ->
  Lfm_lang.Leak.hit ->
  Lfm_base.Diagnostic.t
(** One hit as an error at [at]; [what] starts the message ("The chapter"); [fix] (default {!fix}).
*)

val hits :
  ?fix:(Lfm_lang.Leak.kind -> string) ->
  file:string ->
  what:string ->
  Lfm_lang.Leak.hit list ->
  Lfm_base.Diagnostic.t list
(** The first {!cap} hits of one file's scan, each at its line. *)

val findings :
  lang:string ->
  ?about_ai:bool ->
  what:string ->
  (Lfm_base.Diagnostic.location * string) list ->
  Lfm_base.Diagnostic.t list
(** A product's own texts (a workbook's cells, a printable's pages), scanned as one: at most one
    finding per text, each at its own location, {!cap} in all. [about_ai]: AI is the product's
    subject, so naming it is fine; saying how it was made never is. *)
