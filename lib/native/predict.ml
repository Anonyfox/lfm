(* native/rust/src/predict.rs. *)
open Engine

type references = { key : string; texts : string list }

let max_references = 3

type window = { paragraphs : string list; references : references option }

let measure windows =
  if windows = [] then Ok []
  else
    (* Each reference set once, however many windows use it. *)
    let sets = ref [] in
    let index (r : references) =
      let rec find k = function
        | [] -> None
        | (s : references) :: rest ->
            if s.key = r.key && (s.texts == r.texts || s.texts = r.texts) then Some k
            else find (k - 1) rest
      in
      match find (List.length !sets - 1) !sets with
      | Some k -> k
      | None ->
          sets := r :: !sets;
          List.length !sets - 1
    in
    let used = List.map (fun w -> Option.map index w.references) windows in
    let sets = List.rev !sets in
    if List.exists (fun (s : references) -> List.length s.texts > max_references) sets then
      Error "more than three reference texts for one window"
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
               ( "sets",
                 `List
                   (List.map
                      (fun (s : references) ->
                        `Assoc
                          [
                            ("key", `String s.key);
                            ("texts", `List (List.map (Frame.blob w) s.texts));
                          ])
                      sets) );
               ( "windows",
                 `List
                   (List.map2
                      (fun win set ->
                        `Assoc
                          [
                            ("paragraphs", `List (List.map (Frame.blob w) win.paragraphs));
                            ("set", match set with Some k -> `Int k | None -> `Null);
                          ])
                      windows used) );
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
                     (fun m ->
                       match m with
                       | `List ps ->
                           Array.of_list
                             (List.map
                                (function
                                  | `Float f -> f | `Int i -> float_of_int i | _ -> malformed "bits")
                                ps)
                       | _ -> malformed "model")
                     (match models with `List l -> l | _ -> malformed "window"))
              in
              let n = 1 + match win.references with Some r -> List.length r.texts | None -> 0 in
              if
                Array.length models <> n
                || Array.exists (fun a -> Array.length a <> List.length win.paragraphs) models
              then malformed "another number of models or paragraphs";
              models)
            windows per)

let%test "bits per paragraph, alone and after references, one set for many windows" =
  let refs = { key = "test"; texts = [ "the cat sat on the mat. "; "zzzz" ] } in
  let w = { paragraphs = [ "the cat sat on the mat."; "the cat sat." ]; references = Some refs } in
  match measure [ w; w; { w with references = None } ] with
  | Ok [ a; b; c ] ->
      Array.length a = 3
      && a = b
      && Array.length c = 1
      && c.(0) = a.(0)
      &&
      let total m = Array.fold_left ( +. ) 0. a.(m) in
      total 1 < total 0 && total 2 > total 1
  | _ -> false
