(** A file of the output, by its path inside the output folder (["pricing/index.html"]). *)

type file = { src : string; stamp : Lfm_base.Fs.stamp option }
(** A file on disk that ships as it is, with its stamp when the compile took it: what the checks
    read is what publish ships, or publish refuses ({!unchanged}). *)

type body =
  | Bytes of string  (** Made in memory: pages, CSS, JS, the sitemap. *)
  | Link of file
      (** An immutable file to hard-link: an encode in the [.lfm/] cache, never edited in place. *)
  | Copy of file  (** A source file to copy as it is: the author may edit it in place later. *)

type t = { path : string; body : body }

val file : string -> file
(** The file, stamped now. *)

val unchanged : ?linked:bool -> file -> bool
(** Its stamp is still the one taken: nothing wrote it since the compile took it. A [linked] file
    (lfm's own read-only cache) is compared without its ctime, which every hard link to it changes.
*)

val read : body -> string option
(** The bytes: in memory, or read from the file. *)

val assets : string
(** ["_assets"]: the folder of files named by their content. The same name is the same bytes, so
    publish, the dev server and the verify memo may rely on a name alone. *)

val asset : string -> string
(** [asset name]: its path in the output, ["_assets/<name>"]. *)
