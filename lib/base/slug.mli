(** Slugs: names as file names and URL segments. *)

val make : ?max:int -> fallback:string -> string -> string
(** Lowercase ASCII letters and digits joined by single dashes: German letters spelled out (ä ae, ö
    oe, ü ue, ß ss), other Latin letters without their accents (é e, ł l, ç c), everything else a
    break. With [max], at most that many bytes, cut at a dash past the first 20 when there is one.
    [fallback] when nothing is left. *)

val file_name : fallback:string -> string -> string -> string
(** [file_name ~fallback title ext]: [title] as a file name every system accepts, with [.ext]: its
    letters and spaces kept as written, control characters, slashes, backslashes, colons, asterisks,
    question marks, double quotes, angle brackets and bars dropped, trailing dots and spaces trimmed
    (Windows drops them), at most 120 bytes cut at a code point, a Windows device name ([CON],
    [nul], [COM1]) before the first dot followed by ["_"]; [fallback] when nothing is left. *)
