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
