(* native/rust/src/predict.rs. *)
open Engine

type window = { paragraphs : string list; lang : string option }

let measure windows =
  if windows = [] then Ok []
  else
    let size =
      List.fold_left
        (fun n w -> List.fold_left (fun n p -> n + String.length p) n w.paragraphs)
        0 windows
    in
    let w = Frame.writer ~size () in
    let request =
      Frame.encode w
        (`Assoc
           [
             ( "windows",
               `List
                 (List.map
                    (fun win ->
                      `Assoc
                        [
                          ("paragraphs", `List (List.map (Frame.blob w) win.paragraphs));
                          ("lang", match win.lang with Some l -> `String l | None -> `Null);
                        ])
                    windows) );
           ])
    in
    call "the predictability engine" predict_measure request (fun v _ ->
        let per = list "bits" v in
        if List.length per <> List.length windows then malformed "another number of windows";
        List.map2
          (fun win models ->
            let models =
              Array.of_list
                (List.map
                   (function
                     | `List ps ->
                         Array.of_list
                           (List.map
                              (function
                                | `Float f -> f | `Int i -> float_of_int i | _ -> malformed "bits")
                              ps)
                     | _ -> malformed "model")
                   (match models with `List l -> l | _ -> malformed "window"))
            in
            if
              Array.length models = 0
              || Array.exists (fun a -> Array.length a <> List.length win.paragraphs) models
            then malformed "another number of paragraphs";
            models)
          windows per)

let%test "bits per paragraph, alone and after the language's references" =
  let w = { paragraphs = [ "the cat sat on the mat."; "the cat sat." ]; lang = Some "en" } in
  match measure [ w; w; { w with lang = None }; { w with lang = Some "xx" } ] with
  | Ok [ a; b; c; d ] ->
      Array.length a = 4 && a = b && Array.length c = 1 && c.(0) = a.(0) && d = c
  | _ -> false
[@@ocamlformat "disable"]
