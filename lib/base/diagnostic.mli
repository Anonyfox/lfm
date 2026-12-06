(** A finding: what is wrong, where, and the concrete fix. Every finding lfm reports is one of
    these, whatever produced it (a rule, the command line, the compiler itself). *)

type location = { file : string; line : int; column : int }

type t = {
  rule : Rule_id.t;
  severity : Severity.t;
  location : location option;
  message : string;  (** One sentence: what is wrong. *)
  fix : string;  (** One sentence: what to do about it. *)
}

val to_json : t -> Json.t
