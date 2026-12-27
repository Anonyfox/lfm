(** What a chat assistant's answer leaves behind when it is pasted: citation markers its own
    interface would have drawn, links to files in its sandbox, and the campaign tag it puts on the
    pages it cites. Machine tokens, the same in every language; no author writes them. *)

val pattern : string
(** Their pattern in text, for {!Fold}: lowercase, without a boundary of its own to add. *)

val in_link : string -> string option
(** What a link's address holds of them: the assistant's [utm_source] value
    ([utm_source=chatgpt.com]) or a sandbox path ([sandbox:/mnt/data/plan.pdf]), as written. *)
