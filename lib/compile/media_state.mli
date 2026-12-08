(** One media run's shared state (5.4, 6.2): the files its pages reference, what it found, its image
    cache and its index. Each stage of {!Media} reads and adds to it. Findings are reported from the
    sequential stages; whatever the parallel rewrite still writes goes through {!locked}. *)

type page = {
  path : string;
  dir : string;
  html : Lfm_html.Html.node list;
  config_dirs : string -> string list;
      (** The folders of the config files that hold this text as a value, for this page: a path from
          config resolves from its config file's folder (5.4). *)
}

type source = {
  abs : string;
  display : string;
  mutable pages : string list;  (** The pages that use it, the latest first. *)
  mutable info : (Lfm_native.Image.info, string) Stdlib.result option;  (** After {!probe}. *)
  mutable digest : string option;
  stamp : Lfm_base.Fs.stamp option;
      (** Taken when the source is first seen, before any read of it. *)
}
(** A file the pages reference. [display] is the path the author wrote; [abs] is what ships, which
    for a rendered SVG template is its render in the cache. *)

type t

val create : root:string -> outdir:string -> t

val root : t -> string
(** Absolute: the boundary every reference stays inside, and the home of [.lfm/]. *)

val real_root : t -> string
(** [root] with its symlinks followed. *)

val outdir : t -> string

val cache : t -> string
(** [.lfm/img]. *)

val locked : t -> (unit -> 'a) -> 'a

val report : t -> Lfm_base.Diagnostic.t -> unit
(** Each finding once. *)

val findings : t -> Lfm_base.Diagnostic.t list
(** In the order they were reported. *)

val source : t -> ?display:string -> string -> source
(** The source at an absolute path, registered the first time it is asked for. *)

val write_cached : t -> file:string -> string -> string -> string option
(** [write_cached t ~file name text]: a generated file (a rendered SVG, the identicon) in the cache,
    under its content-addressed [name], written only when absent; [None], reported at [file], when
    [.lfm/] cannot take it. *)

val all : t -> source list
(** Every source registered, by path. Not locked: for the sequential stages. *)

val probe : t -> unit
(** Every image source's format and size, in one native call; unchanged files from the index. CMYK
    JPEGs are reported. *)

val digest : t -> source -> string
(** The source's content digest, from the index when it is unchanged; hashed outside the lock, so
    two domains may hash one file once each but never wait on it. Raises [Sys_error] when the file
    cannot be read. *)

val read : t -> int
(** Files probed or hashed so far; on an unchanged site the index answers for all. *)

val written : t -> string list
(** Cache entries this run wrote or found in place. *)

val save_index : ?now:float -> t -> unit
(** Keeps this run's sources only, so the index never outgrows the site. [now]: when the save
    happens, for {!Lfm_base.Fs.settled}; tests pass a later time. *)
