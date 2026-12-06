type location = { file : string; line : int; column : int }

type t = {
  rule : Rule_id.t;
  severity : Severity.t;
  location : location option;
  message : string;
  fix : string;
}

let to_json d : Json.t =
  `Assoc
    [
      ("rule", `String (Rule_id.to_string d.rule));
      ("severity", `String (Severity.to_string d.severity));
      ( "location",
        match d.location with
        | None -> `Null
        | Some l ->
            `Assoc [ ("file", `String l.file); ("line", `Int l.line); ("column", `Int l.column) ] );
      ("message", `String d.message);
      ("fix", `String d.fix);
    ]
