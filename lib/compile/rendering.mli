(** The render stage (section 6): the site's components, and every page rendered with its config,
    its site and the components, in parallel. *)

type page = {
  page : Lfm_site.Discover.page;
  value : Lfm_tmpl.Value.t;  (** Its [page] value. *)
  result : (Lfm_html.Html.node list * string list, Lfm_base.Diagnostic.t list) result;
      (** Its tree and the components it called, or why it did not render. *)
  warnings : Lfm_base.Diagnostic.t list;
  fields : string list;  (** The fields its template reads. *)
  calls : string list option;
      (** The components it calls in any branch; [None] if it did not parse. *)
  tagged : (string * string) list;
      (** Each link given parameters by [linkParams] ({!Link_params}): the address it ships with,
          and the one written. *)
}

type t = {
  pages : page list;
  fields : string list;  (** Every field a page or component reads: the schema's "read". *)
  unused : Lfm_base.Diagnostic.t list;  (** [template.unused]. *)
}

val none : t
(** No page rendered (the site's config or model has errors). *)

type component
(** A checked component and the inputs its clean callers depend on. *)

val definition : component -> Lfm_tmpl.Component.t
(** Its definition with exact diagnostic positions. *)

val components : string -> string list -> component list * Lfm_base.Diagnostic.t list
(** The components in [_shared/] under the root, by name: parsed, structured, their inputs inferred.
*)

val run :
  ?par:Lfm_par.t ->
  site:Lfm_tmpl.Value.t ->
  site_shape:Lfm_tmpl.Check.shape ->
  comps:component list ->
  whole:bool ->
  (Lfm_site.Discover.page * Lfm_tmpl.Value.t) list ->
  t
(** Every page with its value. [whole]: every page of the site is here and in scope, the only case
    in which a component no call reaches is reported unused. *)
