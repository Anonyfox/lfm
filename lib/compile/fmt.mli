(** lfm fmt (section 7): the templates and config of a site or page in canonical form, and what
    compile reports about it. *)

type result = {
  changed : string list;  (** Files rewritten. *)
  unchanged : int;  (** Files canonical already. *)
  findings : Lfm_base.Diagnostic.t list;  (** Files that could not be formatted, and why. *)
}

val run : ?only:string -> Lfm_site.Discover.project -> result
(** Rewrites every file not in canonical form; [only] (an absolute path): that one file of the
    project, reported when it is none of its templates or config. A template that does not parse, or
    config that is not valid JSON, is left as it is and reported. *)

val unformatted :
  ?par:Lfm_par.t -> ?profile:string -> Lfm_site.Discover.project -> Lfm_base.Diagnostic.t list
(** One [fmt.unformatted] warning for each file lfm fmt would change, a profile's overlays among
    them when the compile reads them. *)
