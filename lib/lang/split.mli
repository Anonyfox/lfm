(** Words and sentences, split one way for all of lfm: the copy rules, copy.machine, the site rules
    and the reader model read the same units. *)

val normalise : string -> string
(** Text as lfm matches phrases in it: lowercase ({!Lfm_base.Utf8.lowercase}), curly and modifier
    apostrophes straight, no-break spaces plain. One pass that decodes only non-ASCII bytes; the
    result is never longer than the text. *)

val fold_words : ('a -> int -> int -> 'a) -> 'a -> string -> 'a
(** [fold_words f init s] folds [f] over the byte spans [\[start, stop)] of {!words}, in order,
    without copying them. *)

val is_word_at : string -> int -> bool
(** Whether the code point at a byte is a word character ({!Lfm_base.Utf8.word}); ASCII without
    decoding. *)

val words : string -> string list
(** Runs of letters and digits, apostrophes inside them included: ["it's"] is one word. *)

val word_count : string -> int
(** [List.length (words s)] without the list. *)

val sentences : ?lang:string -> string -> (int * int) list
(** Byte spans of the sentences, without the white space around them. A sentence ends at a run of
    [. ! ? …], the closing quotes and brackets after it, then white space or the end; a line break
    ends one too. It does not end where the next word starts in lowercase ("e.g. this", "usw. und",
    "wait… then"), after an initial ("J. K. Rowling"), after a known abbreviation of the language
    ("Dr.", "z. B.", "bzw."), or, in German, after a day or ordinal before a word ("am 24.
    Dezember", "das 3. Kapitel"). *)

val sentence_texts : ?lang:string -> string -> string list
(** The sentences' text, from {!sentences}. *)

val closer : int -> bool
(** Closing quotes and brackets that may follow a sentence's end: straight and curly double quotes,
    the right single quote, closing parenthesis and bracket, and the German and French closers. *)

val quote_mark : int -> bool
(** The marks that open or close a quotation, whatever the language: straight and curly double
    quotes, the low German opener, and single and double guillemets. Not the single curly quotes,
    which are apostrophes too. *)

val ender : int -> bool
(** The marks that end a sentence: [. ! ?] and the ellipsis. *)
