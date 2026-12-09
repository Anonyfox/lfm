(** The shared copy engine (section 13), as Go lfm shipped it: the rules and tells of {!Copy_data}
    over blocks of text (paragraphs, headings, labels), with the same thresholds. Texts are
    normalised once; every pattern runs in one call of the regex engine. Pages, text files and the
    deliverables share it; it never rewrites input. *)

type allow = { rule : string; phrase : string }
(** A justified exception ([copyAllow]): the phrase is not reported for the rule; an empty phrase
    turns the rule off. *)

type hit = {
  rule : string;
  block : int;  (** Where it is, or for a count over blocks, where it starts. *)
  text : string;  (** The matched text, or for [copy.tells] the whole message. *)
  phrase : string;  (** [copy.tells]: the phrase found. *)
  count : int;
}

val analyze :
  ?allow:allow list ->
  ?sentence_blocks:bool array ->
  lang:string ->
  string array ->
  (hit list, string) result
(** Every rule that applies to the language ([en], [de] or another, from {!language}).
    [sentence_blocks]: which blocks count for duplicate sentences and rhythm (not titles, metadata
    or dated records); all by default. [Error]: the pattern engine could not answer, which a caller
    reports rather than reading as a clean text. *)

val language : string -> string -> string
(** [language explicit text]: the explicit tag's language ([de-AT] is [de]), else the one of
    copy.machine's 8 the text's function words name ({!Lfm_lang.Detect}), else German or English by
    any of their words, else [any]. *)

val normalize : string -> string
(** Lowercase, straight quotes and apostrophes, plain spaces: as every pattern is written. *)

val sentences : string -> (int * int) list
(** Byte spans of sentences, split as Go lfm split them. *)

val words : string -> string list
(** Runs of letters and digits. *)

val dashes : string -> int
(** Em dashes used as breaks; one between two numbers is a range. *)

type ban = { phrase : string; regex : string }
(** A project ban ([copyBans]): a phrase, matched as whole words, or a regex; one of them. *)

val validate_regex : string -> (unit, string) result

val bans : ban list -> string array -> ((int * int * string) list, string) result
(** Every match: the ban's index, the block, the matched (normalised) text. *)

val patterns : string list
(** Every built-in pattern, for measurements. *)
