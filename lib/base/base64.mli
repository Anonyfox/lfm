val encode : string -> string
(** Standard Base64 with padding (RFC 4648 section 4), as data URLs need it. *)

val decode : string -> string option
(** Standard or URL-safe Base64, padding optional, whitespace skipped; [None] for any other
    character. *)
