(* Frames: the page painted as a visitor scrolls it. *)
open Engine

type input = { html : string; base : string; width : int; height : int }

type options = {
  frames : bool;
  full : bool;
  scale : float;
  dark : bool;
  reduced : bool;
  scripts : bool;
  format : [ `Png | `Jpeg | `Webp | `Rgb ];
  limit : int;
}

let default =
  {
    frames = true;
    full = false;
    scale = 1.;
    dark = false;
    reduced = false;
    scripts = true;
    format = `Png;
    limit = 0;
  }

type full = { image : string; width : int; height : int; cut : bool }
type frames = { height : float; shots : (float * string) list; full : full option }

let num k v =
  match req k v with
  | `Float f -> f
  | `Int i -> float_of_int i
  | _ -> malformed (k ^ " is not a number")

let frames ?(options = default) ?(paths = []) ~(files : Style.file list) docs =
  if docs = [] then Ok []
  else
    let size =
      List.fold_left (fun n (_, d) -> n + String.length d.html) 0 docs
      + List.fold_left (fun n (f : Style.file) -> n + String.length f.data) 0 files
    in
    let w = Frame.writer ~size () in
    let request =
      Frame.encode w
        (`Assoc
           [
             ("paths", `List (List.map (fun p -> `String p) paths));
             ("frames", `Bool options.frames);
             ("full", `Bool options.full);
             ("scale", `Float options.scale);
             ("dark", `Bool options.dark);
             ("reduced", `Bool options.reduced);
             ("scripts", `Bool options.scripts);
             ( "format",
               `String
                 (match options.format with
                 | `Png -> "png"
                 | `Jpeg -> "jpeg"
                 | `Webp -> "webp"
                 | `Rgb -> "rgb") );
             ("limit", `Int options.limit);
             ( "files",
               `List
                 (List.map
                    (fun (f : Style.file) ->
                      `Assoc [ ("url", `String f.url); ("data_blob", Frame.blob w f.data) ])
                    files) );
             ( "docs",
               `List
                 (List.map
                    (fun (_, (d : input)) ->
                      `Assoc
                        [
                          ("html_blob", Frame.blob w d.html);
                          ("base", `String d.base);
                          ("width", `Int d.width);
                          ("height", `Int d.height);
                        ])
                    docs) );
           ])
    in
    call "the painter" frames_render request (fun v blob ->
        paired "docs" docs (list "docs" v)
        |> List.map (fun ((k, _), x) ->
            ( k,
              match opt_str "error" x with
              | Some e -> Error e
              | None ->
                  Ok
                    {
                      height = num "height" x;
                      shots =
                        List.map (fun s -> (num "scroll" s, blob s "jpeg_blob")) (list "shots" x);
                      full =
                        Option.map
                          (fun f ->
                            {
                              image = blob f "blob";
                              width = int_of_float (num "width" f);
                              height = int_of_float (num "height" f);
                              cut = (match req "cut" f with `Bool b -> b | _ -> false);
                            })
                          (opt "full" x);
                    } )))

(* ── Tests: through the real archive ── *)

let%test "frames: every half screen to the bottom, JPEGs, a sticky header where it sticks" =
  let html =
    {|<!doctype html><html lang=en><body style="margin:0"><header style="position:sticky;top:0;height:60px;background:#c00"></header><div style="height:1600px;background:#eee"></div>|}
  in
  match frames ~files:[] [ ((), { html; base = "https://x.dev/"; width = 390; height = 844 }) ] with
  | Ok [ ((), Ok f) ] ->
      f.height = 1660.
      && List.map fst f.shots = [ 0.; 422.; 816. ]
      && List.for_all (fun (_, j) -> String.length j > 100 && String.sub j 0 2 = "\xff\xd8") f.shots
  | _ -> false
