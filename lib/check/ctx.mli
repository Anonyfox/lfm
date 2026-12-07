(** One page being checked: its {!Dom}, its facts and the findings its rules report. A context lives
    on one domain while its page is checked, so nothing in it is shared. *)

type t

val make : Page.t -> t
val page : t -> Page.t
val dom : t -> Dom.t

val styles : t -> Lfm_native.Style.doc option
(** The page's styles, when they are the styles of this page's tree: a mismatch (another element
    count or name) is an [lfm.internal] finding and no styles. *)

val enabled : t -> Lfm_base.Rule.t -> bool
(** The rule is not off on this page. *)

val report : t -> Lfm_base.Rule.t -> ?el:int -> string -> fix:string -> unit
(** A finding of the rule at its level on this page (dropped when off), at the element [el] when
    given: in the file and on the line the element was written, else in the page's file. A rule
    never chooses its severity: the catalogue and the config do. *)

val location : t -> int option -> Lfm_base.Diagnostic.location
(** Where a finding at this element goes (see {!report}); the page's file without one. *)

val findings : t -> Lfm_base.Diagnostic.t list
(** In the order reported. *)

(** A fact: something about the page, computed by one module from explicit inputs (the page and
    other facts), once per page, and only when a rule asks for it. *)
module Fact : sig
  type ctx := t
  type 'a t

  val v : string -> (ctx -> 'a) -> 'a t
  (** [v name compute], defined while modules initialise. *)

  val get : ctx -> 'a t -> 'a
  (** The fact for this page, computed on first use. A fact that needs itself, directly or through
      others, raises [Invalid_argument] naming it. *)
end
