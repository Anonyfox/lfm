open Lfm_base

let stored =
  [ ".docx"; ".pptx"; ".xlsx"; ".pdf"; ".epub"; ".ttf"; ".otf"; ".woff2"; ".jpg"; ".png"; ".zip" ]

let text name =
  let n = String.lowercase_ascii name in
  not (List.exists (Filename.check_suffix n) stored)

let zip entries =
  let entries = List.sort (fun (a, _) (b, _) -> compare a b) entries in
  let rec twice = function
    | (a, _) :: ((b, _) :: _ as rest) -> if a = b then Some a else twice rest
    | _ -> None
  in
  match twice entries with
  | Some n -> Error n
  | None ->
      let texts = List.filter (fun (n, b) -> text n && b <> "") entries in
      let packed =
        match Lfm_native.Deflate.compress (List.map snd texts) with
        | Ok out when List.length out = List.length texts ->
            List.map2 (fun (n, b) (z, crc) -> (n, (b, z, crc))) texts out
        | _ -> []
      in
      Ok
        (Zip.pack ~date:(2026, 1, 1)
           (List.map
              (fun (n, b) ->
                match List.assoc_opt n packed with
                | Some (raw, z, crc) when String.length z < String.length raw ->
                    Zip.Deflated { name = n; data = z; crc; size = String.length raw }
                | _ -> Zip.File (n, b))
              entries))

let%test "the same files make the same archive in any order; a name twice is refused" =
  let licence = String.concat "\n" (List.init 50 (fun _ -> "Permission is granted to use it.")) in
  let files = [ ("b.docx", "PK docx"); ("fonts/OFL.txt", licence); ("a.pdf", "%PDF") ] in
  match (zip files, zip (List.rev files), zip (("a.pdf", "x") :: files)) with
  | Ok a, Ok b, Error "a.pdf" -> (
      a = b
      &&
      match Lfm_testkit.unzip a with
      | Some entries ->
          List.map fst entries = [ "a.pdf"; "b.docx"; "fonts/OFL.txt" ]
          && List.assoc "fonts/OFL.txt" entries = licence
          && String.length a < String.length licence
      | None -> false)
  | _ -> false
