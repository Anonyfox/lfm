(** Pages and sites (section 1), as a pure classification over a directory listing. The caller does
    the IO; this module decides what is a root, a group or a page, and reports every folder that
    breaks the rules, each with a fix. *)

type entry = { name : string; is_dir : bool }

type fs = {
  list : string -> entry list option;
  file : string -> bool;
  id : string -> string option;
  cwd : unit -> string;
}
(** [list path] is the entries of a directory ([None] if it is not one); [file path] whether a
    regular file is there (the search for a root asks this, never listing a parent); [id path] its
    identity on the disk (device and inode), so a symlink cycle is walked once; [cwd ()] the folder
    relative starting folders are resolved against. The classifier never touches the disk itself. *)

type page = {
  path : string;
      (** The page's URL path and ID (section 4): ["/"], ["/pricing"], ["/blog/post"]. *)
  dir : string;  (** Its folder. *)
  products : string list;
      (** Restrict this page to these product IDs. Empty selects the page itself and all its
          products. *)
}

val template : page -> string
(** Its template, [page.html] in its folder: the file a page's findings point at. *)

type project =
  | Standalone of page  (** A page with no root above it; it builds into its own [output/]. *)
  | Site of { root : string; pages : page list; scope : string list; components : string list }
      (** [pages] is every page of the site in URL order (listings and links need them all); [scope]
          the paths of the pages under the starting folder, the ones to compile; [components] the
          [_shared/] names. *)

val discover : fs -> string -> (project, Lfm_base.Diagnostic.t list) result
(** Classify from a starting folder: a root, a group or a page handles exactly what lies there
    (section 1, Running anywhere). Every rule violation found is reported, not only the first. The
    starting folder may be relative or end in a slash ([.], [blog/], [..]); every path in the answer
    is absolute and normalised. *)

val is_slug : string -> bool
(** [[a-z0-9]+(-[a-z0-9]+)*]. *)

val profile_name : string -> bool
(** A build profile's name ([lfm compile --profile preview]): a slug. Its files are
    [lfm-root.<name>.json] and [lfm.<name>.json], its output [_output-<name>/]. *)

val slugify : string -> string
(** The slug spelling of a folder name, for the fix: [Blog_Posts] → [blog-posts]. *)
