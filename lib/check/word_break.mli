(** Words a line breaks inside, with no hyphen drawn: what [overflow-wrap: anywhere] or
    [word-break: break-all] does to a word too long for its box, and what a soft hyphen does in
    lfm's engine, which breaks there without drawing the hyphen yet. *)

type t = { start : int; break : int; stop : int }
(** Byte offsets in the text: the word, without the punctuation around it, and where it breaks. *)

val broken : Lfm_native.Style.text -> t list
(** Each word broken between two letters or digits of alphabetic scripts (Latin, Greek, Cyrillic and
    the like). Scripts that break between any two letters (Chinese, Japanese, Korean, Thai) never
    count, nor a token that is not a word: an address, a path, a number with a unit. *)

val shown : string -> t -> string
(** The word as read, with [|] where it breaks: ["Schädlingsbekämp|fer"]. *)
