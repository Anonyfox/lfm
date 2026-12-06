type t = string

let valid_segment s =
  s <> ""
  && String.for_all (function 'a' .. 'z' | '0' .. '9' | '-' -> true | _ -> false) s
  && s.[0] <> '-'
  && s.[String.length s - 1] <> '-'

let of_string s =
  match String.split_on_char '.' s with
  | _ :: _ :: _ as segments when List.for_all valid_segment segments -> Ok s
  | _ ->
      Error
        (Printf.sprintf "%s is not a rule ID: use lowercase segments joined by dots" (Text.quote s))

let v s = match of_string s with Ok id -> id | Error why -> invalid_arg why
let to_string id = id

let%test "accepts catalogue IDs" =
  List.for_all
    (fun s -> Result.is_ok (of_string s))
    [ "design.eyebrows"; "lfm.usage"; "copy.cross-page" ]

let%test "rejects malformed IDs" =
  List.for_all
    (fun s -> Result.is_error (of_string s))
    [ ""; "design"; "Design.x"; "a..b"; "a.-b"; "a.b." ]
