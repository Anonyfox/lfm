(** How a printable reaches buyers (rewrite/printable.md 7), from [sell] in its config: on its page
    (the default), its PDFs and download page in the output under its unlisted [path]; in shops, a
    package in the distribution; in a bundle, its files handed to the bundle. *)

type t = {
  output : (string * string) list;  (** Paths inside the output and their bytes. *)
  distribution : (string * string) list;  (** Paths inside the distribution folder. *)
  path : string option;  (** The download folder, when it sells on its page. *)
  facts : string list;  (** What the files hold, as proven: for guides and the bundle. *)
  findings : Lfm_base.Diagnostic.t list;
}

val make :
  ?copy:Lfm_check.Page.copy ->
  ?art:Build.art ->
  file:string ->
  dir:string ->
  lang:string ->
  config:Lfm_site.Config.t option ->
  offer:(int * string) option ->
  taken:(string -> bool) ->
  Deliverable.t ->
  t
(** [config]: [deliverables.printable]; [offer]: the price of the offer it names; [taken path]:
    whether a page, group or [_] name of the site already uses that first path segment; the
    package's files are named inside its own folder; [copy]: the project's copy policy, for the
    listing's copy; [art]: where the plan's pictures come from, which the listing's AI line
    declares. *)

val product :
  ?par:Lfm_par.t ->
  site:Lfm_tmpl.Value.t ->
  site_shape:Lfm_tmpl.Check.shape ->
  components:Lfm_tmpl.Component.t list ->
  page:Lfm_tmpl.Value.t ->
  title:string ->
  look:Build.look option ->
  Lfm_deliver.Context.t ->
  Lfm_deliver.Product.t option
(** What compile ships and reports for a page with a printable: made ({!Deliverable.make}) from the
    page's value and the site's components, then sold. *)
