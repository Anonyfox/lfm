(** Compile a project in memory: every page rendered with its effective config, its site and the
    site's components. Nothing touches the output folder here; {!Publish} writes only a clean
    result. *)

type output = Output.t

type result = {
  pages : int;  (** Pages compiled: the ones in scope. *)
  outputs : output list;
  findings : Lfm_base.Diagnostic.t list;
  partial : bool;  (** Only part of a site was compiled; the rest of its output is kept. *)
  cache : (string * string list) option;
      (** The image cache and the entries this build used: swept after a full publish (6.3). *)
  encoded : int * float;  (** Image variants encoded now, and the seconds that took (6.4). *)
}

val compile : ?par:Lfm_par.t -> Lfm_site.Discover.project -> result
(** [par] spreads per-page work over cores; the result is the same with or without it. *)

val output_dir : Lfm_site.Discover.project -> string
(** [output/] of a standalone page, [_output/] of a site's root. *)
