(** [lfm check] on a text file (section 7): the copy rules (the shared engine, the tells,
    placeholders, triplet endings, copy.machine) on its prose, each finding at the line its block
    starts on. [lang] is the file's language; without it, German or English is told by function
    words, and other languages are read with copy.machine's language-agnostic features only. *)

val check_blocks :
  ?lang:string ->
  ?copy:Page.copy ->
  (string * Lfm_base.Diagnostic.location) list ->
  Lfm_base.Diagnostic.t list
(** The copy rules on prose that is not markup, each block with where it was written: the shared
    engine and the tells (with the project's [copyAllow]), the project's bans that are not scoped to
    a selector, placeholders, triplet endings past ten and copy.machine. Text files and shop
    listings go through it; pages and printed documents run the same detectors on their tree
    ({!Copy_rules}, {!Site}), so a pattern added to the copy engine reaches every one of them. *)

val check : file:string -> ?lang:string -> Lfm_lang.Prose.block list -> Lfm_base.Diagnostic.t list
