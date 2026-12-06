(** A file of the output, by its path inside the output folder (["pricing/index.html"]). *)

type body =
  | Bytes of string  (** Made in memory: pages, CSS, JS, the sitemap. *)
  | Link of string
      (** An immutable file to hard-link: an encode in the [.lfm/] cache, never edited in place. *)
  | Copy of string  (** A source file to copy as it is: the author may edit it in place later. *)

type t = { path : string; body : body }
