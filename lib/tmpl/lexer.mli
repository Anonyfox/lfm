(** Splits a template into text and tags: [{{ … }}], [{% … %}], [{# … #}], with [-] whitespace
    trimming and [{% raw %}] blocks. Text is kept verbatim; trimming is applied here, so the parser
    sees final text. *)

type kind = Print | Stmt

type token =
  | Text of string * Ast.loc
  | Tag of { kind : kind; body : string; loc : Ast.loc; body_loc : Ast.loc }
      (** [body] is the inside of the tag, without delimiters and trim markers; [body_loc] is where
          it starts. *)

val tokens : string -> token list
(** Raises [Ast.Problem] for a tag that is never closed. *)

val find_close : string -> int -> string -> int option
(** [find_close src from "}}"]: where the closer of a tag whose body starts at [from] is, past
    string literals and nested braces. *)
