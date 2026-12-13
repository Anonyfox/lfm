(** Text left standing in for content: one list for the copy rules, the checkout links, sample
    content of templates and decks, a paper's front matter and the book, so a stand-in one of them
    knows is a stand-in to all. Lowercase. *)

val filler : string list
(** Dummy text: [lorem ipsum], [dolor sit amet]. *)

val names : string list
(** Stand-in names, companies and addresses of sample content: [john doe], [max mustermann], [acme],
    [123 main st], [foo bar]. Prose may name them for a reason (a law book's John Doe), so only
    sample content, copy and front matter read them. *)

val here : string list
(** "your … here" stand-ins, with and without "goes": [your headline here], [your name goes here].
*)

val phrases : names:bool -> string list
(** {!filler} and {!here}, with {!names} when [names]. *)

val find : names:bool -> string -> string option
(** The first of {!phrases} in a text, in any case, as whole words; as the text writes it. *)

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

val email : string -> bool
(** A stand-in address: one on a reserved domain ({!Lfm_base.Href.reserved_email}), one whose domain
    is named example ([ann@example.de]), or one whose local part documentation uses ([test@],
    [user@], [noreply@]). *)
