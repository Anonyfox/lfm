(** [mounts] (section 6.2): paths of the host lfm does not build. A folder mount ships a folder
    there byte for byte (through {!Public}), its pages are link targets and sitemap entries; a route
    mount is answered by another server: links under it are accepted and its sitemap is listed in
    robots.txt. *)

type t

val of_config : Lfm_site.Config.t option -> t list
(** The mounts the site's config (lfm-root.json, or a standalone page's lfm.json) declares; a
    relative folder from that file's folder. *)

val check : pages:string list -> t list -> Lfm_base.Diagnostic.t list
(** [config.invalid]: a page lfm builds inside a mount, a folder that is not one, a sitemap beside a
    folder, a sitemap that is neither a path nor an https URL. *)

val folders : t list -> (string * string) list
(** Each mounted folder that exists, with the output folder it ships to ([docs/]). *)

val target : t list -> string -> bool option
(** Whether a site path under a mount leads somewhere (a route: always; a folder: to one of its
    files); [None] when no mount holds it. *)

val pages : t list -> string list
(** The mounted folders' pages that are not [noindex], as site paths: the sitemap lists them. *)

val sitemaps : t list -> string list
(** The routes' own sitemaps, as written: robots.txt lists them. *)
