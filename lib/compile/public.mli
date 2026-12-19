(** Fixed-URL files (6.2): [public/] in a page and [_public/] at a site's root ship verbatim to that
    folder of the output. A file there replaces lfm's default at the same URL ([robots.txt],
    [sitemap.xml], [favicon.ico]); any other collision is an error. *)

val ships : string -> bool
(** Whether a public file's basename passes the OS and editor junk filter. *)

val collect :
  root:string ->
  folders:(string * string) list ->
  Output.t list ->
  Output.t list * Lfm_base.Diagnostic.t list
(** [folders]: each source folder with its prefix in the output (["about/"]). Returns the outputs
    with the public files added (replaced defaults removed), and the collisions. *)

val listing : string -> (string * string) list
(** The files of a folder outside the site (a mount), as (path inside it, absolute path); a symlink
    may not lead out of the folder. *)
