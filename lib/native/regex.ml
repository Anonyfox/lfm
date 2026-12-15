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
    call "the regular expression engine" regex_scan request (fun v blob ->
        let np = List.length patterns and nt = List.length texts in
        let errors = Array.of_list (list "errors" v) in
        if Array.length errors <> np then malformed "another number of patterns than asked";
        let b = blob v "matches_blob" in
        let n = String.length b in
        let pos = ref 0 in
        let u32 () =
          if !pos + 4 > n then malformed "the matches end early";
          let x = Int32.to_int (String.get_int32_le b !pos) land 0xFFFF_FFFF in
          pos := !pos + 4;
          x
        in
        let found = Array.init np (fun _ -> Array.make nt []) in
        for j = 0 to nt - 1 do
          for _ = 1 to u32 () do
            let p = u32 () in
            let a = u32 () in
            let e = u32 () in
            if p >= np then malformed "a match of no pattern";
            found.(p).(j) <- (a, e) :: found.(p).(j)
          done
        done;
        if !pos <> n then malformed "matches for more texts than asked";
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
