(** Small readers of concept.md's cells and lines, shared by the section and deliverable checks. *)

val quoted : string -> string list
(** The phrases in quotes at the start of a text, separated only by spaces, commas or semicolons;
    any quote mark ({!Lfm_base.Utf8.quote_mark}) opens one and the next closes it. *)

val prose : string -> string option
(** The part of a font-family cell that explains instead of naming a typeface, if any. *)

val placeholder : string -> string option
(** A template placeholder left in a line ("<shape, corners …>"). *)

val hex_value : string -> bool
(** A hex colour: [#] and 3, 4, 6 or 8 hex digits. *)

val dated : string -> bool
(** "2026-10-18: …": a real day, then the entry. *)

val local_links : string -> string list
(** The targets of relative Markdown links ([[text](target)]). *)

val local_path : string -> (string, unit) result option
(** A link target as a local path: [None] for web links, [Some (Error ())] for paths that leave the
    folder, [Some (Ok path)] for a relative file. *)
