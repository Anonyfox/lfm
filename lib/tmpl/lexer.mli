(** Splits a template into text and tags: [{{ … }}], [{% … %}], [{# … #}], with [-] whitespace
    trimming and [{% raw %}] blocks. Text is kept verbatim; trimming is applied here, so the parser
    sees final text. *)

type kind = Print | Stmt

type token =
  | Text of string * Ast.loc
  | Tag of { kind : kind; body : string; loc : Ast.loc; body_loc : Ast.loc }
      (** [body] is the inside of the tag, without delimiters and trim markers; [body_loc] is where
          it starts. *)

exception Error of Ast.loc * string * string
(** Where, what is wrong, the fix. *)

val tokens : string -> token list
