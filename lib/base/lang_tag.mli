(** BCP 47 language tags (RFC 5646), by their syntax: [en], [de-AT], [zh-Hant-TW], [sr-Latn],
    [es-419], [en-US-x-twain]. Language subtags of four to eight letters are refused: none is
    registered, so such a tag is a language's name written by mistake ([english]). *)

val well_formed : string -> bool
