(** Prose read from a tool's inputs: Markdown and text by their blocks, HTML by the prose a reader
    sees, each block with the line it starts on, and the text's language. *)

type doc = {
  name : string;
  lang : string;
  blocks : (string * int) array;  (** Each block's text and the line it starts on. *)
}

val read : ?lang:string -> Input.text -> doc
(** The text's blocks, and its language: as given, else the page's own, else told from the text. *)
