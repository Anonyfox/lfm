(** A finding: what is wrong, where, and the concrete fix. Every finding lfm reports is one of
    these, whatever produced it (a rule, the command line, the compiler itself). Findings are made
    through {!Rule.report}, so each names a rule in the catalogue. *)

type position = { line : int; column : int }
(** 1-based; [column] counts characters. *)

type location = { file : string; at : position option }
(** A file, and the position inside it when the finding has one. A finding about a whole file (a
    missing image, a broken folder) has none, and prints as the bare path. *)

type t = {
  rule : Rule_id.t;
  severity : Severity.t;
  location : location option;
  message : string;  (** One sentence: what is wrong. *)
  fix : string;  (** One sentence: what to do about it. *)
}

val file : ?line:int -> ?column:int -> string -> location
(** A location in a file: at [line] (and [column], default 1) when given, the whole file when not.
*)

val key : t -> string
(** A finding's identity across compiles: rule, place and message, without severity or fix. *)

val to_json : t -> Json.t

val of_json : Json.t -> t option
(** A finding as {!to_json} writes it; [None] for anything else. *)
