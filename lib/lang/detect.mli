(** Which of copy.machine's 8 languages a text is written in (section 13), by its function words:
    [en], [de], [fr], [es], [it], [pt], [nl] or [pl]. [None] when the text says too little, or no
    language stands out clearly. *)

val languages : string list
val language : string -> string option
