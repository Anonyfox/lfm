(** The unlisted folder a deliverable's files are served from: the only lock on them. *)

val min_length : int
(** 16. *)

val valid : string -> bool
(** Lowercase letters, digits and single hyphens, starting and ending with a letter or digit, at
    least {!min_length} long. *)

val fresh : unit -> string
(** A new path of 24 characters, unguessable: letters and digits that cannot be misread. *)
