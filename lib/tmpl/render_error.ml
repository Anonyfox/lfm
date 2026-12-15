open Ast
open Lfm_base

(* A render failure: its rule, where, what is wrong, the fix. [file] is set on the way out of a
   component, so a failure inside one is located in the component's own file. *)
type failure = { rule : Rule.t; file : string option; loc : loc; what : string; fix : string }

exception Fail of failure

let finding_of default (f : failure) =
  Rule.at f.rule (Option.value f.file ~default) ~line:f.loc.line ~column:f.loc.column f.what
    ~fix:f.fix

let fail rule loc what fix = raise (Fail { rule; file = None; loc; what; fix })

(* A failure the checker finds before rendering too: worded once, in Reason. *)
let refuse loc reason =
  let rule, what, fix = Reason.describe reason in
  fail rule loc what fix
