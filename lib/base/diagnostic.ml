type position = { line : int; column : int }
type location = { file : string; at : position option }

type t = {
  rule : Rule_id.t;
  severity : Severity.t;
  location : location option;
  message : string;
  fix : string;
}

let file ?line ?(column = 1) file = { file; at = Option.map (fun line -> { line; column }) line }

let key d =
  Printf.sprintf "%s|%s|%s" (Rule_id.to_string d.rule)
    (match d.location with
    | Some { file; at = Some p } -> Printf.sprintf "%s:%d" file p.line
    | Some { file; at = None } -> file
    | None -> "")
    d.message

let to_json d : Json.t =
  `Assoc
    [
      ("rule", `String (Rule_id.to_string d.rule));
      ("severity", `String (Severity.to_string d.severity));
      ( "location",
        match d.location with
        | None -> `Null
        | Some l ->
            `Assoc
              (("file", `String l.file)
              ::
              (match l.at with
              | Some p -> [ ("line", `Int p.line); ("column", `Int p.column) ]
              | None -> [])) );
      ("message", `String d.message);
      ("fix", `String d.fix);
    ]

(* A finding as {!to_json} writes it, read back: stored verdicts are read by the hook and lfm dev. *)
let of_json (j : Json.t) =
  let field k l = List.assoc_opt k l in
  let str k l = match field k l with Some (`String s) -> Some s | _ -> None in
  match j with
  | `Assoc l -> (
      match (str "rule" l, str "severity" l, str "message" l, str "fix" l) with
      | Some rule, Some sev, Some message, Some fix -> (
          let severity =
            if sev = "error" then Some Severity.Error
            else if sev = "warn" then Some Severity.Warning
            else None
          in
          let location =
            match field "location" l with
            | Some (`Assoc loc) -> (
                match str "file" loc with
                | Some f ->
                    let at =
                      match (field "line" loc, field "column" loc) with
                      | Some (`Int line), Some (`Int column) -> Some { line; column }
                      | _ -> None
                    in
                    Some (Some { file = f; at })
                | None -> None)
            | Some `Null | None -> Some None
            | _ -> None
          in
          match (Rule_id.of_string rule, severity, location) with
          | Ok rule, Some severity, Some location -> Some { rule; severity; location; message; fix }
          | _ -> None)
      | _ -> None)
  | _ -> None

let%test "a finding reads back as it was written" =
  let d =
    {
      rule = Rule_id.v "a.b";
      severity = Severity.Warning;
      location = Some (file ~line:3 ~column:2 "x.html");
      message = "m";
      fix = "f";
    }
  in
  let e = { d with location = None; severity = Severity.Error } in
  of_json (to_json d) = Some d && of_json (to_json e) = Some e && of_json (`Int 1) = None
