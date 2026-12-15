(* An engine can discover additional URLs only while parsing (transitive
   CSS imports, a book's illustrations). Ask the resolver again with the
   requested inputs, including negative answers. No directory prefetch and
   no second CSS parser. Each round must add at least one new answer. *)
open Lfm_base
open Engine

let resolve ~root file =
  let path = Fs.absolute file in
  if not (Fs.is_under ~dir:root path) then `Outside
  else
    try
      let real = Fs.realpath path in
      if Fs.is_under ~dir:(Fs.realpath root) real then `Data (Fs.read real) else `Outside
    with Unix.Unix_error _ -> `Data None

let call ?(resolve = resolve) ?(initial = []) ~root engine f build decode =
  let root = Fs.absolute root in
  let rec send resources =
    let w = Frame.writer () in
    let enc (file, value) =
      let fields =
        match value with
        | `Outside -> [ ("outside", `Bool true) ]
        | `Data None -> []
        | `Data (Some s) -> [ ("data", Frame.blob w s) ]
      in
      (file, `Assoc fields)
    in
    let request =
      Frame.encode w (`Assoc (("resources", `Assoc (List.map enc resources)) :: build w))
    in
    match
      Engine.call engine f request (fun v blob ->
          match list "need" v with
          | [] -> `Done (decode v blob)
          | files ->
              `More
                (List.map (function `String name -> name | _ -> malformed "resource name") files))
    with
    | Error e -> Error e
    | Ok (`Done result) -> Ok result
    | Ok (`More names) ->
        let fresh =
          List.filter
            (fun name -> not (List.mem_assoc name resources))
            (List.sort_uniq String.compare names)
        in
        if fresh = [] then Error (engine ^ " requested the same resource twice")
        else send (List.map (fun file -> (file, resolve ~root file)) fresh @ resources)
  in
  send (List.map (fun file -> (file, resolve ~root file)) initial)
