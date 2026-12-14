(** Proof and writing (rewrite/migrate.md 5, 6). *)

type proof = {
  ran : bool;  (** [false] while errors in where pages go stand: there is no tree to build yet. *)
  findings : Lfm_base.Diagnostic.t list;
      (** [migrate.render] where a page's body differs from its old output, and the build's own
          errors that come from the migration (templates, components, the site's structure). *)
  compared : int;  (** Pages compared with their old output. *)
  unverified : string list;  (** Pages with no current old output to compare, by path. *)
}

val prove : Plan.t -> proof
(** The plan's tree staged in a temporary folder (lfm's files only, hard-linked), compiled in memory
    as lfm compile would, each page compared with its Go project's [output/index.html]: words,
    links, media, controls and landmarks, in order. The temporary folder is always removed. *)

val apply : Plan.t -> (unit, string) result
(** The plan written: only inside a git repository whose tree is clean (git is the undo). New files
    go to a staging folder beside the project first, then everything moves into place; the staging
    folder is always removed. *)
