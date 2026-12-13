(** Embedded OpenType 2.1, uncompressed: the [.fntdata] a .pptx embeds (rewrite/deck.md 6). A
    little-endian header that repeats the face's OS/2, head and name facts, then the TrueType file
    unchanged. PowerPoint for Windows and Mac show a deck in its own faces from it. *)

val of_font : string -> (string, string) result
(** [of_font bytes]: the EOT of a TrueType or OpenType file, byte for byte as Go lfm wrote it; an
    error when the file is no font or its OS/2 table lacks the code page ranges (86 bytes). *)
