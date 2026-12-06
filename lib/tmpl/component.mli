(** A shared part of a site (_shared/<name>/): its template and what it reads (5.3). One record,
    made by {!Check.infer}, that the checker and the renderer both take. *)

type t = {
  name : string;
  file : string;  (** Its HTML file, where findings inside it are located. *)
  nodes : Structure.node list;
  inputs : string list;  (** The names it reads and does not bind: what a call passes. *)
  uses_caller : bool;  (** It places a slot with [caller()], so it is called with [{% call %}]. *)
}
