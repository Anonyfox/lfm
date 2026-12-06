type t = { command : string; headline : string option; findings : Diagnostic.t list; next : string }

let count sev r = List.length (List.filter (fun (d : Diagnostic.t) -> d.severity = sev) r.findings)
let errors = count Severity.Error
let warnings = count Severity.Warning

let exit_code ~strict_warnings r =
  if errors r > 0 || (strict_warnings && warnings r > 0) then 1 else 0

let to_json r : Json.t =
  `Assoc
    [
      ("command", `String r.command);
      ("headline", match r.headline with None -> `Null | Some h -> `String h);
      ("errors", `Int (errors r));
      ("warnings", `Int (warnings r));
      ("findings", `List (List.map Diagnostic.to_json r.findings));
      ("next", `String r.next);
    ]

let%test "warnings exit 1 only when strict" =
  let w : Diagnostic.t =
    { rule = Rule_id.v "a.b"; severity = Warning; location = None; message = "m"; fix = "f" }
  in
  let r = { command = "c"; headline = None; findings = [ w ]; next = "n" } in
  exit_code ~strict_warnings:false r = 0 && exit_code ~strict_warnings:true r = 1
