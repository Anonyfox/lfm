val of_name : string -> string
(** A name as the start of file names: lowercase letters and digits joined by [-], German letters
    spelled out, at most 60 characters, cut at a word; [printable] when nothing is left. *)
