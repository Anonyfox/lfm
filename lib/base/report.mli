(** What a command tells its caller: a headline, the findings, and the one next step. The terminal,
    [--json] and the agent hook all render this one value, so they never disagree (C8). *)

type t = {
  command : string;  (** ["compile"], ["check"], … *)
  headline : string option;  (** The summary line, e.g. ["compiled 135 pages in 412 ms"]. *)
  findings : Diagnostic.t list;
  data : (string * Json.t) list;
      (** What the command answers besides findings ([lfm config]'s values, [lfm version]'s
          engines); [--json] carries it as fields, the terminal as the command prints it. Its keys
          never repeat the report's own fields ({!make} refuses that). *)
  next : string;  (** The next step, always present. *)
}

val make :
  ?headline:string ->
  ?findings:Diagnostic.t list ->
  ?data:(string * Json.t) list ->
  next:string ->
  string ->
  t

val errors : t -> int
val warnings : t -> int

val exit_code : strict_warnings:bool -> t -> int
(** [0] clean or only warnings; [1] with errors, or with warnings under [--strict-warnings] (section
    7). *)

val to_json : t -> Json.t
