(** BCP 47 language tags (RFC 5646), by their syntax: [en], [de-AT], [zh-Hant-TW], [sr-Latn],
    [es-419], [en-US-x-twain]. Language subtags of four to eight letters are refused: none is
    registered, so such a tag is a language's name written by mistake ([english]). *)

val well_formed : string -> bool

val folder : string -> bool
(** A folder named as a well-formed tag, written in lowercase as file names are: [en], [de],
    [pt-br]. The folders a deliverable keeps one language's sources in. *)

val primary : string -> string
(** The primary language subtag, lowercased: [primary "DE-at"] is ["de"], [primary "en_US"] is
    ["en"] (an underscore, as POSIX locales write it, separates too); [""] for an empty tag. *)

val region : string -> string option
(** The region subtag, uppercased: [region "de-ch"] is [Some "CH"], [region "zh-Hant-TW"] is
    [Some "TW"], [region "es-419"] is [Some "419"], [region "sr-Latn"] is [None]. It is read where
    BCP 47 places it: after the language, extended language and script subtags, before any variant,
    extension or private use. *)
