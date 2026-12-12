(** Slugs: names as file names and URL segments. *)

val make : ?max:int -> fallback:string -> string -> string
(** Lowercase ASCII letters and digits joined by single dashes: German letters spelled out (ä ae, ö
    oe, ü ue, ß ss), other Latin letters without their accents (é e, ł l, ç c), everything else a
    break. With [max], at most that many bytes, cut at a dash past the first 20 when there is one.
    [fallback] when nothing is left. *)
