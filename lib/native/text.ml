(* native/go/text.go: Go's regexp and lfm's aitext package. *)
open Engine

let scan patterns texts =
  if patterns = [] then Ok [||]
  else
    let w = Frame.writer () in
    let request =
      Frame.encode w
        (`Assoc
           [
             ("patterns", `List (List.map (fun p -> `String p) patterns));
             ("texts", `List (List.map (fun t -> `String t) texts));
           ])
    in
    call "the regular expression engine" regex_scan request (fun v _ ->
        let errors =
          Array.of_list
            (List.map
               (function `String s -> s | `Null -> "" | _ -> malformed "errors")
               (list "errors" v))
        in
        let matches = Array.of_list (list "matches" v) in
        if
          Array.length errors <> List.length patterns
          || Array.length matches <> List.length patterns
        then malformed "another number of patterns than asked";
        Array.mapi
          (fun i e ->
            if e <> "" then Error e
            else
              let per =
                match matches.(i) with
                | `List l -> Array.of_list l
                | `Null -> [||]
                | _ -> malformed "matches"
              in
              let per =
                if Array.length per = 0 then Array.make (List.length texts) `Null else per
              in
              if Array.length per <> List.length texts then
                malformed "another number of texts than asked";
              Ok
                (Array.map
                   (function
                     | `Null -> []
                     | `List ms ->
                         List.map
                           (function `List [ `Int a; `Int b ] -> (a, b) | _ -> malformed "match")
                           ms
                     | _ -> malformed "match list")
                   per))
          errors)

type signal = { feature : string; detail : string; weight : float }
type passage = { attributed : bool; paragraph : int; contribution : float; signals : signal list }

type estimate = {
  words : int;
  score : float;
  likely : bool;
  signals : signal list;
  strongest : int;
  passages : passage list;
}

let num k v = match opt k v with Some (`Float f) -> f | Some (`Int i) -> float i | _ -> 0.

let signals k v =
  List.map
    (fun s -> { feature = str "feature" s; detail = str "detail" s; weight = num "weight" s })
    (list k v)

let estimate ?(passages = 3) texts =
  if texts = [] then Ok []
  else
    let w = Frame.writer () in
    let request =
      Frame.encode w
        (`Assoc
           [
             ( "texts",
               `List
                 (List.map
                    (fun (ps, lang) ->
                      `Assoc
                        [
                          ("paragraphs", `List (List.map (fun p -> `String p) ps));
                          ("lang", `String lang);
                          ("passages", `Int passages);
                        ])
                    texts) );
           ])
    in
    call "the AI-text estimate" aitext request (fun v _ ->
        let rs =
          List.map
            (fun r ->
              {
                words = (match opt "words" r with Some (`Int n) -> n | _ -> 0);
                score = num "score" r;
                likely = (match opt "likely" r with Some (`Bool b) -> b | _ -> false);
                signals = signals "signals" r;
                strongest = (match opt "strongestParagraph" r with Some (`Int n) -> n | _ -> 0);
                passages =
                  List.map
                    (fun p ->
                      {
                        attributed =
                          (match opt "Attributed" p with Some (`Bool b) -> b | _ -> false);
                        paragraph = (match opt "Paragraph" p with Some (`Int n) -> n | _ -> 0);
                        contribution = num "Contribution" p;
                        signals = signals "Signals" p;
                      })
                    (list "passages" r);
              })
            (list "results" v)
        in
        if List.length rs <> List.length texts then malformed "another number of results than texts";
        rs)

let%test "Go's regexp: every match, compile errors by pattern, Unicode classes" =
  match
    scan
      [ "(?i)\\bunlock your potential\\b"; "\\p{L}+lich"; "(" ]
      [ "Unlock your potential today."; "freundlich und sachlich" ]
  with
  | Ok [| Ok a; Ok b; Error _ |] ->
      a.(0) = [ (0, 21) ] && a.(1) = [] && b.(1) = [ (0, 10); (15, 23) ]
  | _ -> false

let%test "the estimate: short text is not judged; a call answers every text" =
  match estimate [ ([ "Too short to judge." ], "en"); ([], "") ] with
  | Ok [ a; b ] -> (not a.likely) && a.words = 4 && b.words = 0
  | _ -> false
