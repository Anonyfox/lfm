(** How a printable reaches buyers (rewrite/printable.md 7): its PDFs as goods, which the spine
    places by [sell] (a download page, a freebie's page, a bundle), and in shops a package in the
    distribution. *)

type t = {
  goods : Lfm_deliver.Goods.t option;
      (** What a buyer downloads, once printed: {!Lfm_deliver.Product} places it by [sell]. *)
  distribution : (string * string) list;  (** Paths inside the distribution folder. *)
  facts : string list;  (** What the files hold, as proven: for guides and the bundle. *)
  findings : Lfm_base.Diagnostic.t list;
}

val make :
  ?copy:Lfm_check.Page.copy ->
  ?art:Build.art ->
  ?seller:string ->
  file:string ->
  dir:string ->
  lang:string ->
  offer:(int * string) option ->
  settings:Lfm_deliver.Settings.t ->
  Deliverable.t ->
  t
(** [settings]: how it sells and where, read and checked ({!Lfm_deliver.Settings.read}); [offer]:
    the price of the offer it names; the package's files are named inside its own folder; [copy]:
    the project's copy policy, for the listing's copy; [art]: where the plan's pictures come from,
    which the listing's AI line declares. *)

val product :
  ?par:Lfm_par.t ->
  ?id:string ->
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
