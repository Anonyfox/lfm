(** A page's [updated] date (section 4), the day its content last changed for readers: its sitemap
    [lastmod] and [page.updated]. The author sets it; lfm reminds. It keeps, in [.lfm/updated], the
    day it last saw for each page and a digest of the page's own words then (its template in
    canonical form and its config's content keys), and reports [seo.updated] while the words have
    moved on and the day, before today, has not. A lost record only skips a reminder. *)

type entry
(** What the record holds for one page. *)

val day : Lfm_site.Config.t -> string option
(** The day a config's [updated] gives, [YYYY-MM-DD], when it is one. *)

type page = {
  path : string;  (** The page's path, as {!Lfm_site.Discover.page} has it. *)
  template : string;
  own : Lfm_site.Config.t;  (** Its own [lfm.json], as written. *)
}

val assess :
  ?remind:bool ->
  root:string ->
  today:Lfm_base.Day.t ->
  page list ->
  Lfm_base.Diagnostic.t list * (string * entry option) list
(** For the pages in scope: an [updated] after today ([config.invalid]), the reminders, and what the
    record holds for each once the output is published. *)

val save : string -> (string * entry option) list -> unit
(** Write the record under the project's root after a publish: each page's new entry, [None]
    dropping it; other pages' entries stay. *)
