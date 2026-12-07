(** A page's offers, read from its config ([offers], inherited from the root) and checked as config:
    [commerce.config], [commerce.price], [commerce.fields], and [commerce.checkout] on each checkout
    link. Findings point at the key that holds the problem; an offer defined in the root is reported
    once, however many pages inherit it. *)

val read : Lfm_site.Config.t -> Lfm_check.Page.offer list * Lfm_base.Diagnostic.t list
