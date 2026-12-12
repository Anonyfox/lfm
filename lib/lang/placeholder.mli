(** Text left standing in for content: one list for the copy rules, the checkout links and the book,
    so a stand-in one of them knows is a stand-in to all. Lowercase. *)

val filler : string list
(** Dummy text: [lorem ipsum]. *)

val unfinished : string list
(** Words that mark unfinished work, in capitals in the text: [TODO], [TBD], [FIXME]. *)

val bracketed : string list
(** Words that open a bracketed stand-in: [[insert …]], [[your …]], [[TODO …]]. *)

val in_links : string list
(** Words a stand-in link holds in its host, path, query or fragment: [replace], [changeme],
    [your_]. *)

val marked : string -> bool
(** Whether a {!Split.normalise}d text holds a bracketed stand-in ([[insert number]], a whole word
    after the bracket) or a template's [{{]. *)
