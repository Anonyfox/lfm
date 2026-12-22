type t = {
  command : string;
  headline : string option;
  findings : Diagnostic.t list;
  data : (string * Json.t) list;
  next : string;
}

(* The shape of --json: raised when a field changes its meaning or goes, not when one is added. *)
let schema_version = 1

(* The fields every report has; a command's data sits beside them and may not shadow one. *)
let own_fields =
  [ "schemaVersion"; "command"; "headline"; "errors"; "warnings"; "findings"; "next" ]

let make ?headline ?(findings = []) ?(data = []) ~next command =
  (match List.find_opt (fun (k, _) -> List.mem k own_fields) data with
  | Some (k, _) -> invalid_arg ("Report.make: data field " ^ k ^ " shadows the report's own")
  | None -> ());
  { command; headline; findings; data; next }

let count sev r = List.length (List.filter (fun (d : Diagnostic.t) -> d.severity = sev) r.findings)
let errors = count Severity.Error
let warnings = count Severity.Warning

let exit_code ~strict_warnings r =
  if errors r > 0 || (strict_warnings && warnings r > 0) then 1 else 0

let to_json r : Json.t =
  `Assoc
    ([
       ("schemaVersion", `Int schema_version);
       ("command", `String r.command);
       ("headline", match r.headline with None -> `Null | Some h -> `String h);
       ("errors", `Int (errors r));
       ("warnings", `Int (warnings r));
       ("findings", `List (List.map Diagnostic.to_json r.findings));
     ]
    @ r.data
    @ [ ("next", `String r.next) ])

let%test "warnings exit 1 only when strict" =
  let w = Rule.at_level Warning Base_rules.config_invalid "m" ~fix:"f" in
  let r = make "c" ~findings:[ w ] ~next:"n" in
  exit_code ~strict_warnings:false r = 0 && exit_code ~strict_warnings:true r = 1

let%test "data sits between the findings and the next step" =
  match to_json (make "version" ~data:[ ("version", `String "1") ] ~next:"n") with
  | `Assoc l ->
      List.map fst l
      = [
          "schemaVersion";
          "command";
          "headline";
          "errors";
          "warnings";
          "findings";
          "version";
          "next";
        ]
  | _ -> false

let%test "data cannot shadow the report's own fields" =
  match make "x" ~data:[ ("next", `Null) ] ~next:"n" with
  | _ -> false
  | exception Invalid_argument _ -> true
