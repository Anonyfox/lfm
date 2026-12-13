(** Sample text a buyer judges a template or a deck by: what reads as left standing in, shouted or
    decorated. Documents and decks check every text of their sample content here. *)

type issue = { message : string; hint : string }

val marks : string
(** The pictographs lfm sets itself or documents use as typography (☐ ☒ ★ ❦ ❧): never an emoji
    finding. *)

val issues : string -> issue list
(** What reads wrong in one sample text: a stand-in ({!Placeholder.find}, names included), a long
    run of capitals, an emoji ({!Lfm_base.Utf8.emoji}) other than {!marks}. One issue of each kind
    at most. *)
