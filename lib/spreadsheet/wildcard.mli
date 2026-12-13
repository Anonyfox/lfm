(** The wildcards of criteria, MATCH and SEARCH: [*] any run of characters, [?] one character, [~]
    the next character as it is. Case-insensitive, by character (an umlaut is one), and linear in
    the text times the pattern whatever the stars. *)

type t

val has_wildcards : string -> bool
(** Whether the text holds [*] or [?]. *)

val compile : string -> t

val matches : t -> string -> bool
(** The whole text matches. *)

val search : t -> string -> int option
(** The character index (from 0) where the leftmost match starts. *)
