(** Text and patterns folded to ASCII (section 13), so a pattern set compiles without Unicode
    classes, which cost the regex engine most of its compile time. Folding is exact: text is
    lowercased, a non-ASCII letter (one of lfm's word characters, {!Lfm_base.Utf8.word}) becomes a
    token of three capitals, punctuation lfm's patterns name becomes a control byte each; patterns
    are rewritten to match, and a construct that cannot be rewritten exactly is refused. *)

type patterns
(** Patterns folded, or why each one cannot be. *)

val patterns : string list -> patterns
(** Patterns in Rust regex syntax with Unicode classes ([\p{L}], [\w], [.]), lowercase, without
    inline flags. *)

val once : string list -> unit -> patterns
(** [once ps]: [ps] folded the first time it is called, the same patterns after; safe on several
    domains at once, where a lazy value must not be forced. *)

val refused : patterns -> string list
(** Why the patterns that do not fold cannot: none when all do. *)

val scan : patterns -> string list -> (((int * int) list array, string) result array, string) result
(** As {!Lfm_native.Regex.scan}, matching as the Unicode patterns would on the texts lowercased,
    with offsets in the texts as given. A pattern that does not fold says why, as one that does not
    compile does. *)
