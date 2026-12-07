(** Predictability for copy.machine (section 13), through the Rust engine: the bits each paragraph
    of a window costs under an adaptive byte context model (orders 0 to 5, Witten-Bell blending),
    alone and primed with its language's reference texts. The references are counted when lfm is
    built ([native/rust/assets/references]); every window is scored once for all its models, windows
    in parallel. *)

type window = { paragraphs : string list; lang : string option }
(** [lang]: whose references score the window too; [None], or a language without references, scores
    it alone. *)

val measure : window list -> (float array array list, string) result
(** Per window, per model (alone, then each of its language's references: generic, current, human),
    per paragraph: bits. Paragraphs are read as one text with a blank line after each; a paragraph's
    bits include its blank line. *)
