(** What lfm migrate will do to a folder (rewrite/migrate.md 3–4), worked out entirely in memory:
    the Go projects found, where each page goes, the components, every file written, moved and
    removed, the files kept because they are not lfm's, and the findings. Nothing here touches the
    disk except to read. *)

type page = {
  old_dir : string;  (** The Go project's folder, relative to the root ([""] for the root). *)
  new_dir : string;  (** Where the page goes, relative to the root. *)
  path : string;  (** Its URL path: [/afterwork/]. *)
}

type t = {
  root : string;  (** The folder migrated, absolute. *)
  site : bool;  (** Several pages: a site; else one page in place. *)
  site_dir : string;
      (** The site's root, relative ([""] is the root itself): the deepest folder holding every
          project when it holds nothing else, else a folder of its own ([site/], [web/]). *)
  pages : page list;
  components : (string * string list) list;  (** Each component and the pages calling it. *)
  writes : (string * string) list;  (** Each file written: its path from the root, its bytes. *)
  moves : (string * string) list;  (** Each file moved: from, to, paths from the root. *)
  stays : string list;
      (** lfm's files of a page that stays in its folder and are not rewritten, paths from the root:
          with [writes] and [moves], the whole of the migrated tree. *)
  slash : bool;
      (** The site's URL style, from how the Go pages wrote their urls: [false] when most have no
          trailing slash ([trailingSlash: false] in [lfm-root.json]). *)
  removes : string list;  (** Each file or folder removed, paths from the root. *)
  kept : string list;  (** What is not lfm's and stays as it is, paths from the root. *)
  dropped : string list;  (** Rule levels for rules lfm no longer has, as [id (page)]. *)
  findings : Lfm_base.Diagnostic.t list;
  prune : string list;
      (** Folders removed once the moves and removals leave them empty, deepest first: every folder
          above a file moved or removed. *)
}

val make : string -> (t, [ `Migrated | `Empty ]) result
(** The plan for a folder; [Error] when it holds no Go lfm project: [`Migrated] when it is an lfm
    project already, [`Empty] when there is nothing lfm's there. *)

val errors : t -> int
(** Findings that stand in the way of writing. *)
