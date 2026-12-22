type picture = { src : string; bytes : string; ext : string; px : int; py : int }

let inside src =
  String.starts_with ~prefix:"images/" src
  && (not (Lfm_base.Text.contains src "://"))
  && not (Lfm_base.Text.contains src "..")

let load ~dir ~shown wanted =
  let table = Hashtbl.create 8 and problems = ref [] in
  let inside_ok = List.filter (fun (_, _, src) -> inside src) wanted in
  List.iter
    (fun (o, line, src) ->
      if not (inside src) then
        problems :=
          ( o,
            line,
            Printf.sprintf "Image %s is not in images/." (Lfm_base.Text.quote src),
            Printf.sprintf "Put pictures in %s/images and reference them as images/name.png." shown
          )
          :: !problems)
    wanted;
  let read =
    List.sort_uniq compare (List.map (fun (_, _, s) -> s) inside_ok)
    |> List.filter_map (fun src ->
        Option.map (fun b -> (src, b)) (Lfm_base.Fs.read (Filename.concat dir src)))
  in
  (* The probe reads each file by its path. *)
  let probed =
    match
      Lfm_native.Image.probe (List.map (fun (src, _) -> (src, Filename.concat dir src)) read)
    with
    | Ok r -> Ok r
    | Error e -> Error e
  in
  (* No answer at all is lfm's fault, said as such, never "not a PNG or JPEG". *)
  let unprobed = match probed with Error e -> Some e | Ok _ -> None in
  let probed = match probed with Ok r -> r | Error _ -> [] in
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
  let seen = Hashtbl.create 8 in
  List.iter
    (fun (o, line, src) ->
      if (not (Hashtbl.mem table src)) && not (Hashtbl.mem seen (line, src)) then (
        Hashtbl.replace seen (line, src) ();
        let message, fix =
          if unprobed <> None && List.mem_assoc src read then
            ( Printf.sprintf "lfm could not read the picture %s: %s." src (Option.get unprobed),
              "Report it to lfm with the picture: this is lfm's fault." )
          else if List.mem_assoc src read then
            ( Printf.sprintf "Image %s is not a PNG or JPEG." src,
              "Every app shows PNG and JPEG; convert it." )
          else
            ( Printf.sprintf "Image %s does not exist." src,
              Printf.sprintf "Add the file to %s/images." shown )
        in
        problems := (o, line, message, fix) :: !problems))
    inside_ok;
  (table, List.rev !problems)

(* As {!Fonts.link}. *)
let link p = Printf.sprintf "images/%s.%s" (Digest.to_hex (Digest.string p.src)) p.ext

let linked pictures =
  Hashtbl.fold (fun _ p acc -> (link p, p.bytes) :: acc) pictures []
  |> List.sort (fun (a, _) (b, _) -> String.compare a b)

let data_url p =
  Printf.sprintf "data:image/%s;base64,%s"
    (if p.ext = "jpg" then "jpeg" else p.ext)
    (Lfm_base.Base64.encode p.bytes)

let size_mm size p ~width =
  let w =
    match size with
    | Lfm_lang.Markdown.Fit -> float_of_int p.px /. 150. *. 25.4
    | Mm mm -> mm
    | Share s -> s *. width
  in
  let w = Float.min w width in
  let h = if p.px > 0 then w *. float_of_int p.py /. float_of_int p.px else 0. in
  (w, h)

let%test "a picture is 150 dpi by default, never wider than its container" =
  let p = { src = "images/a.png"; bytes = ""; ext = "png"; px = 900; py = 300 } in
  let w, h = size_mm Lfm_lang.Markdown.Fit p ~width:200. in
  let w2, _ = size_mm (Lfm_lang.Markdown.Mm 500.) p ~width:120. in
  Float.abs (w -. 152.4) < 1e-9
  && Float.abs (h -. 50.8) < 1e-9
  && w2 = 120.
  && fst (size_mm (Lfm_lang.Markdown.Share 0.5) p ~width:100.) = 50.
