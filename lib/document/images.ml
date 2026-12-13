module M = Lfm_lang.Markdown

type picture = { src : string; bytes : string; ext : string; px : int; py : int }

let inside src =
  String.starts_with ~prefix:"images/" src
  && (not (Lfm_base.Text.contains src "://"))
  && not (Lfm_base.Text.contains src "..")

let load ~dir docs =
  let table = Hashtbl.create 8 and problems = ref [] in
  let wanted = ref [] in
  List.iter
    (fun (d : Source.t) ->
      Source.walk
        (fun b ->
          match b.kind with
          | M.Image { src; _ } ->
              if not (inside src) then
                problems :=
                  ( d,
                    b.line,
                    Printf.sprintf "Image %s is not in images/." (Lfm_base.Text.quote src),
                    "Put pictures in deliverables/document/images and reference them as \
                     images/name.png." )
                  :: !problems
              else wanted := (d, b.line, src) :: !wanted
          | _ -> ())
        d.blocks)
    docs;
  let wanted = List.rev !wanted in
  let read =
    List.sort_uniq compare (List.map (fun (_, _, s) -> s) wanted)
    |> List.filter_map (fun src ->
        Option.map (fun b -> (src, b)) (Lfm_base.Fs.read (Filename.concat dir src)))
  in
  let probed = match Lfm_native.Image.probe read with Ok r -> r | Error _ -> [] in
  List.iter
    (fun (src, r) ->
      match r with
      | Ok (i : Lfm_native.Image.info) when i.format = Png || i.format = Jpeg ->
          Hashtbl.replace table src
            {
              src;
              bytes = List.assoc src read;
              ext = (if i.format = Png then "png" else "jpg");
              px = i.width;
              py = i.height;
            }
      | _ -> ())
    probed;
  List.iter
    (fun (d, line, src) ->
      if not (Hashtbl.mem table src) then
        let message, fix =
          if List.mem_assoc src read then
            ( Printf.sprintf "Image %s is not a PNG or JPEG." src,
              "Every app shows PNG and JPEG; convert it." )
          else
            ( Printf.sprintf "Image %s does not exist." src,
              "Add the file to deliverables/document/images." )
        in
        if not (List.exists (fun (d', l, m, _) -> d' == d && l = line && m = message) !problems)
        then problems := (d, line, message, fix) :: !problems)
    wanted;
  (table, List.rev !problems)

let size_mm size p ~width =
  let w =
    match size with
    | M.Fit -> float_of_int p.px /. 150. *. 25.4
    | Mm mm -> mm
    | Share s -> s *. width
  in
  let w = Float.min w width in
  let h = if p.px > 0 then w *. float_of_int p.py /. float_of_int p.px else 0. in
  (w, h)

let%test "a picture is 150 dpi by default, never wider than its container" =
  let p = { src = "images/a.png"; bytes = ""; ext = "png"; px = 900; py = 300 } in
  let w, h = size_mm M.Fit p ~width:200. in
  let w2, _ = size_mm (M.Mm 500.) p ~width:120. in
  Float.abs (w -. 152.4) < 1e-9
  && Float.abs (h -. 50.8) < 1e-9
  && w2 = 120.
  && fst (size_mm (M.Share 0.5) p ~width:100.) = 50.
