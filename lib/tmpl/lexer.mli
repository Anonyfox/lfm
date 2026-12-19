(** Splits a template into text and tags: [{{ … }}], [{% … %}], [{# … #}], with [-] whitespace
    trimming and [{% raw %}] blocks. Text is kept verbatim; trimming is applied here, so the parser
    sees final text. *)

type kind = Print | Stmt

type token =
  | Text of string * Ast.loc
  | Verbatim of string * Ast.loc  (** A [{% raw %}] block's text. *)
  | Tag of { kind : kind; body : string; loc : Ast.loc; body_loc : Ast.loc }
      (** [body] is the inside of the tag, without delimiters and trim markers; [body_loc] is where
          it starts. *)

val tokens : string -> token list
(** Raises [Ast.Problem] for a tag that is never closed. *)

type span = {
  opener : char;
      (** [{] for an output, [%] for a statement, [#] for a comment: the character after the opening
          brace. *)
  start : int;  (** Of its opening brace. *)
  stop : int;  (** Past its closer; for a raw block, past [{% endraw %}]. *)
  body_start : int;  (** The inside of the tag, without delimiters and trim markers. *)
  body_stop : int;
  trim_before : bool;  (** Written with "-" after its opener. *)
  trim_after : bool;  (** Written with "-" before its closer. *)
  raw : raw option;  (** A [{% raw %}] block: the tag above opens it. *)
}
(** Where a tag, a comment or a raw block is in the source, by byte offsets. *)

and raw = {
  text_start : int;  (** Its text, kept as written. *)
  text_stop : int;
  trim_text : bool;  (** [{%- endraw %}]: the text's trailing white space goes. *)
  trim_next : bool;  (** [{% endraw -%}]: the next text's leading white space goes. *)
}

val spans : string -> span list
(** Every tag, comment and raw block, in order: what {!tokens} reads, and what the formatter
    rewrites. Raises [Ast.Problem] for a tag that is never closed. *)
