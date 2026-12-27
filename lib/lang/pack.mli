(** Language packs (section 13): every language-specific list the copy and design rules read, one
    data file per language (data/pack/<lang>.txt), for the eight languages lfm writes in. Entries
    are Rust regex alternatives, lowercase, that fold to ASCII ({!Fold}). Each entry may carry text
    it must match ([  + text]) and text it must not ([  - text]); every section of every language
    has at least one of each, and the tests run them all through {!pattern}, the matcher the rules
    build on. The tells of generated text stay in {!Tells}: copy.machine's features read them. *)

val sections : string list
(** The sections of every pack, in file order: [reveal], [reveal-except], [negation], [superlative],
    [hype], [food], [benefit], [adjective], [conjunction], [subordinator], [population], [percent],
    [sources], [actions], [sections/how-it-works], [sections/testimonials], [sections/pricing],
    [sections/faq], [proof], [proof-nouns], [badge], [popular], [hedges], [people], [product],
    [places], [photo-to-come]. *)

val languages : string list
(** The languages with a pack, by primary subtag. *)

val known : string -> bool
(** Whether the tag's language has a pack. *)

val entries : lang:string -> string -> string list
(** A section of the tag's language, or of every language (in language order) for a tag without a
    pack: what a rule matches on a page in that language. [{who}] in [proof] is already a number
    followed by one of the language's [proof-nouns]. *)

val words : string list -> string
(** Alternatives as one pattern of whole words or phrases. *)

val pattern : string -> string list -> string
(** The entries of a section as one pattern, as the section is matched on its own: [actions] and
    [popular] as a whole label, [badge] and [photo-to-come] at the start of a text (the latter
    without a boundary at its end), [adjective] as the end of a word, every other section as whole
    words or phrases. *)

type example = { entry : string; matches : string list; misses : string list }

val examples : string -> string -> example list
(** A language's entries of a section, with the text each must and must not match. *)
