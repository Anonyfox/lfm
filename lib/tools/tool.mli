(** What a tool answers: one report as every lfm command gives, the lines its human form prints
    between the headline and the findings, and what it made. *)

type payload =
  | Nothing
  | Text of string
      (** CSS or HTML: on stdout (the report then goes to stderr), or into the [-o] file. *)
  | Files of (string * string) list
      (** Files to write, by path and bytes: written atomically, all or none, once the tool is done.
      *)

type t = {
  report : Lfm_base.Report.t;
  body : string list;
  payload : payload;
  pipes : bool;
      (** The tool's result goes to stdout when it succeeds: its report then always goes to stderr,
          so a pipe or a redirect never receives a report instead of the result. *)
}

val make : ?body:string list -> ?payload:payload -> ?pipes:bool -> Lfm_base.Report.t -> t

val failed : ?pipes:bool -> string -> Lfm_base.Diagnostic.t list -> next:string -> t
(** A tool that could not do its job: the findings say why. *)
