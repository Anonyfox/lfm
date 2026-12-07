(* native/rust/src/regex.rs. *)
open Engine

let scan ?(ascii = false) patterns texts =
  if patterns = [] then Ok [||]
  else
    let w = Frame.writer ~size:(List.fold_left (fun n t -> n + String.length t) 0 texts) () in
    let request =
      Frame.encode w
        (`Assoc
           [
             ("patterns", `List (List.map (fun p -> `String p) patterns));
             ("ascii", `Bool ascii);
             ("texts", `List (List.map (Frame.blob w) texts));
           ])
    in
    call "the regular expression engine" regex_scan request (fun v _ ->
        let np = List.length patterns and nt = List.length texts in
        let errors = Array.of_list (list "errors" v) in
        let per_text = Array.of_list (list "matches" v) in
        if Array.length errors <> np || Array.length per_text <> nt then
          malformed "another number of patterns or texts than asked";
        let found = Array.init np (fun _ -> Array.make nt []) in
        Array.iteri
          (fun j ms ->
            match ms with
            | `List l ->
                List.iter
                  (function
                    | `List [ `Int p; `Int a; `Int b ] when p >= 0 && p < np ->
                        found.(p).(j) <- (a, b) :: found.(p).(j)
                    | _ -> malformed "match")
                  l
            | _ -> malformed "matches")
          per_text;
        Array.mapi
          (fun i e ->
            match e with
            | `String why -> Error why
            | `Null -> Ok (Array.map List.rev found.(i))
            | _ -> malformed "errors")
          errors)

let%test "every match, compile errors by pattern, Unicode classes and case folding" =
  match
    scan
      [ "(?i)\\bunlock your potential\\b"; "\\p{L}+lich"; "(" ]
      [ "Unlock your potential today."; "freundlich und sachlich" ]
  with
  | Ok [| Ok a; Ok b; Error _ |] ->
      a.(0) = [ (0, 21) ] && a.(1) = [] && b.(1) = [ (0, 10); (15, 23) ] && b.(0) = []
  | _ -> false
