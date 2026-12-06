(** Pages and sites (section 1), as a pure classification over a directory listing. The caller does
    the IO; this module decides what is a root, a group or a page, and reports every folder that
    breaks the rules, each with a fix. *)

type entry = { name : string; is_dir : bool }

type fs = { list : string -> entry list option }
(** [list path] is the entries of a directory ([None] if it is not one). Paths are absolute or
    relative, joined with ["/"]; the classifier never touches the disk itself. *)

type page = {
  path : string;
      (** The page's URL path and ID (section 4): ["/"], ["/pricing"], ["/blog/post"]. *)
  dir : string;  (** Its folder. *)
}

type project =
  | Standalone of page  (** A page with no root above it; it builds into its own [output/]. *)
  | Site of { root : string; pages : page list; components : string list }
      (** [pages] are the ones under the starting folder, in URL order; [components] the [_shared/]
          names. *)

val discover : fs -> string -> (project, Lfm_base.Diagnostic.t list) result
(** Classify from a starting folder: a root, a group or a page handles exactly what lies there
    (section 1, Running anywhere). Every rule violation found is reported, not only the first. *)

val is_slug : string -> bool
(** [[a-z0-9]+(-[a-z0-9]+)*]. *)

val slugify : string -> string
(** The slug spelling of a folder name, for the fix: [Blog_Posts] → [blog-posts]. *)
