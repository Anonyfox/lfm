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

val paper : t -> Page.paper option
(** The printed document's paper, when the page is one. *)

val this : t -> string
(** What findings call it: "this page", or "this printable" on paper. *)

val readers : t -> string
(** Who reads it: "visitors" of a page, "buyers" of a printable. *)

val page_of : t -> int array
(** Each element's printed page, from 0; [-1] outside every page, and everywhere on a screen. *)

val pages_text : int list -> string
(** Pages counted from 1 as findings name them: "page 3", "pages 3–5", "pages 2, 4 and 7"; past four
    stretches, "52 pages from 4 to 106". *)

val findings : t -> Lfm_base.Diagnostic.t list
(** In the order reported; on paper, one per rule and template line, naming its pages. *)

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

(** {1 Where the page is} *)

val url : t -> Lfm_base.Href.t option
(** The page's own address (where it is served, else its configured URL); [None] when the site has
    no URL. *)

val base : t -> Lfm_base.Href.t
(** What its references resolve against: {!url}, else the address it was styled at, else a stand-in
    origin, the one a site without a URL has its files known under. *)

val resolve : t -> string -> Lfm_base.Href.t option
(** A reference as the browser reads it: absolute as written, else against {!base}. *)

val asset_at : t -> string -> string option
(** The bytes lfm ships at a reference (fragment dropped); [None] for another origin's file. *)

val shipped_at : t -> string -> Page.shipped option
(** The size (and a raster's pixels) of what lfm ships at a reference. *)

val made_at : t -> string -> Lfm_native.Provenance.t
(** Where the image at a reference says it comes from ({!Page.made}); a [data:] URL as written. *)
