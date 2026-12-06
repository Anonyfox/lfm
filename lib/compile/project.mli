(** The IO edge for pages and sites: the real file system behind {!Lfm_site.Discover}, and loading a
    page's effective config. *)

val fs : Lfm_site.Discover.fs
(** Directory listings from the disk. *)

val root_config :
  Lfm_site.Discover.project -> (Lfm_site.Config.t option, Lfm_base.Diagnostic.t list) result
(** The site's [lfm-root.json]; [None] for a standalone page. *)

val config :
  ?root:Lfm_site.Config.t ->
  Lfm_site.Discover.project ->
  Lfm_site.Discover.page ->
  (Lfm_site.Config.t, Lfm_base.Diagnostic.t list) result
(** The page's [lfm.json] merged over the site's [lfm-root.json] (section 2). *)
