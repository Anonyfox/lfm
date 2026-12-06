(* A component as both the checker and the renderer see it: inferred once by [Check.infer]. *)
type t = {
  name : string;
  file : string;
  nodes : Structure.node list;
  inputs : string list;
  uses_caller : bool;
}
