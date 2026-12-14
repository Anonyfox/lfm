(** Go's text/template syntax, as Go lfm's templates use it (rewrite/migrate.md 4.3): text and
    actions, trim markers already applied to the text around them, comments, pipelines with
    declarations, and the control structures. Only what migration reads; never executed. *)

type arg =
  | Dot  (** [.] *)
  | Field of arg option * string list
      (** [.a.b] ([None]: on the dot), or fields after a value: [$x.a], [(f x).a]. *)
  | Var of string  (** [$x]; [$] is [Var ""]. *)
  | Str of string
  | Num of string  (** As written: [8], [1.5], [-2]. *)
  | Bool of bool
  | Nil
  | Ident of string  (** A function's name. *)
  | Paren of pipeline

and command = arg list
(** A function and its arguments, or one operand. *)

and pipeline = {
  decl : string list;  (** [$i, $v :=]: the variables, without [$]; [[]] for none. *)
  assign : bool;  (** [=] rather than [:=]. *)
  cmds : command list;  (** [a | f b]: f's last argument is a. *)
}

type node =
  | Text of string
  | Action of pipeline * int  (** A pipeline printed or a variable declared, at its line. *)
  | Comment of string
  | If of { branches : (pipeline * node list) list; else_ : node list option; line : int }
  | Range of { pipe : pipeline; body : node list; else_ : node list option; line : int }
  | With of { branches : (pipeline * node list) list; else_ : node list option; line : int }
  | Template of { name : string; arg : pipeline option; line : int }
  | Define of { name : string; body : node list; line : int }
  | Break of int
  | Continue of int

val parse : string -> (node list, int * string) result
(** A template's nodes, or the line and why it does not parse. *)

val show_pipeline : pipeline -> string
(** As Go would write it, for messages. *)
