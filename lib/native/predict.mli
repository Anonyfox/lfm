(** Predictability for copy.machine (section 13), through the Rust engine: the bits each paragraph
    of a window costs under an adaptive byte context model (orders 0 to 5, Witten-Bell blending),
    alone and primed with up to three reference texts. A reference set is built once per process for
    its key; every window is scored once for all its models, windows in parallel. *)

type references = { key : string; texts : string list }
(** Up to {!max_references} texts, named by [key] for the engine's cache (one set per language). *)

val max_references : int

type window = { paragraphs : string list; references : references option }

val measure : window list -> (float array array list, string) result
(** Per window, per model (alone, then each reference in order), per paragraph: bits. Paragraphs are
    read as one text with a blank line after each; a paragraph's bits include its blank line. *)
