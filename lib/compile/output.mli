(** A file of the output, by its path inside the output folder (["pricing/index.html"]). *)

type body =
  | Bytes of string  (** Made in memory: pages, CSS, JS, the sitemap. *)
  | Link of string
      (** An immutable file to hard-link: an encode in the [.lfm/] cache, never edited in place. *)
  | Copy of string  (** A source file to copy as it is: the author may edit it in place later. *)

type t = { path : string; body : body }

val assets : string
(** ["_assets"]: the folder of files named by their content. The same name is the same bytes, so
    publish, the dev server and the verify memo may rely on a name alone. *)

val asset : string -> string
(** [asset name]: its path in the output, ["_assets/<name>"]. *)
