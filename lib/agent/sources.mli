(** The digest of a project's sources (section 8): every file a compile can read, by path and
    content; output, distribution, cache, hidden folders and [node_modules] left out. Only files
    whose size, modification time or inode changed are hashed again; their stamps live in the state
    directory. *)

val digest : ?par:Lfm_par.t -> Lfm_site.Discover.project -> string
(** The digest of the project’s sources and ambient inputs, for stored verdicts. *)

val snapshot : ?par:Lfm_par.t -> Lfm_site.Discover.project -> string
(** The digest, keeping the walk for this run’s validation. *)
