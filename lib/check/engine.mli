(** Runs a catalogue of checks on pages: per page one context, one walk over its elements that
    dispatches each to the checks that asked for its tag, then every check's [finish]. Checks whose
    rules are all off on a page do not start there. A check that fails is reported as [lfm.internal]
    and stops for that page; the others go on. *)

type t

val plan : Check.t list -> t
(** The dispatch tables, built once. Raises [Invalid_argument] when two checks share a name. *)

val run : t -> Page.t -> Lfm_base.Diagnostic.t list
(** The findings for one page, in the order checks report them. *)

val run_ctx : t -> Page.t -> Lfm_base.Diagnostic.t list * Ctx.t
(** {!run}, and the page's context: what site rules summarise before the tree is dropped. *)

val run_all : ?par:Lfm_par.t -> t -> Page.t list -> Lfm_base.Diagnostic.t list
(** Every page's findings, pages in parallel on [par], in page order. *)
