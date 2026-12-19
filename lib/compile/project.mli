(** The IO edge for pages and sites: the real file system behind {!Lfm_site.Discover}, and loading a
    page's effective config. *)

val fs : Lfm_site.Discover.fs
(** Directory listings from the disk. *)

val root_config :
  ?profile:string ->
  Lfm_site.Discover.project ->
  (Lfm_site.Config.t option, Lfm_base.Diagnostic.t list) result
(** The site's [lfm-root.json], with [profile]'s overlay ([lfm-root.<profile>.json]) merged over it
    when there is one; [None] for a standalone page. *)

type loaded = {
  own : Lfm_site.Config.t;
      (** The page's [lfm.json] alone, as written: what the page itself says. *)
  effective : Lfm_site.Config.t;  (** Merged over the site's [lfm-root.json] (section 2). *)
}

val page_config :
  ?profile:string ->
  root:Lfm_site.Config.t option ->
  Lfm_site.Discover.page ->
  (loaded, Lfm_base.Diagnostic.t list) result
(** A page's config, given the site's root config already loaded ([None] for a standalone page),
    with [profile]'s overlay ([lfm.<profile>.json]) merged over its [lfm.json] first. *)

val overlay_file : profile:string -> string -> string
(** A config file's overlay in a profile: [lfm.preview.json] beside [lfm.json]. *)

val has_profile : profile:string -> Lfm_site.Discover.project -> bool
(** Whether any config file of the project has an overlay for [profile]. *)

val config :
  ?profile:string ->
  Lfm_site.Discover.project ->
  Lfm_site.Discover.page ->
  (Lfm_site.Config.t, Lfm_base.Diagnostic.t list) result
(** One page's effective config, its root loaded too: for a single page, as [lfm config] asks. *)

val discover : string -> (Lfm_site.Discover.project, Lfm_base.Diagnostic.t list) result
(** The page or site at this path, or its structure findings. A run records the lookups and
    listings. *)
