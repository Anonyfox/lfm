(** Words and sentences, split one way for all of lfm: the copy rules, copy.machine, the site rules
    and the reader model read the same units. *)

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

val ender : int -> bool
(** The marks that end a sentence: [. ! ?] and the ellipsis. *)
