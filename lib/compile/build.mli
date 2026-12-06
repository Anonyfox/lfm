(** Compile a project in memory: every page rendered with its effective config, its site and the
    site's components. Nothing touches the output folder here; {!Publish} writes only a clean
    result. *)

type output = { path : string; bytes : string }
(** A file of the output, by its path inside the output folder (["pricing/index.html"]). *)

type result = { pages : int; outputs : output list; findings : Lfm_base.Diagnostic.t list }

val compile : Lfm_site.Discover.project -> result

val output_dir : Lfm_site.Discover.project -> string
(** [output/] of a standalone page, [_output/] of a site's root. *)
