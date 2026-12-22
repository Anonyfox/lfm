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

(* The painter asks for fallback faces only on documents that need them.
   Linux font families may be nested below any of the standard roots. *)
let faces names =
  let module Fs = Lfm_base.Fs in
  let found = Hashtbl.create 32 in
  let rec walk depth dir =
    List.iter
      (fun (item : Fs.entry) ->
        let path = Filename.concat dir item.name in
        match item.kind with
        | Dir when depth > 0 -> walk (depth - 1) path
        | File when not (Hashtbl.mem found item.name) -> Hashtbl.add found item.name path
        | _ -> ())
      (Option.value ~default:[] (Fs.list dir))
  in
  if Sys.unix && Fs.directory "/proc/sys/kernel" then (
    List.iter (walk 4) [ "/usr/share/fonts"; "/usr/local/share/fonts" ];
    Option.iter
      (fun home ->
        List.iter (fun d -> walk 4 (Filename.concat home d)) [ ".local/share/fonts"; ".fonts" ])
      (Sys.getenv_opt "HOME"));
  List.map
    (fun name ->
      let path =
        if not (Filename.is_relative name) then Some name else Hashtbl.find_opt found name
      in
      Option.bind path (fun path ->
          Option.map (fun stamp -> (path, Fs.stamp_text stamp)) (Fs.stamp path)))
    names

let font_request load names w =
  let files = faces names in
  let id = Digest.to_hex (Digest.string (Marshal.to_string files [])) in
  let file = function
    | None -> `Null
    | Some (path, _) -> (
        match Lfm_base.Fs.read path with None -> `Null | Some bytes -> Frame.blob w bytes)
  in
  [
    ( "fonts",
      `Assoc
        (("key", `String id) :: (if load then [ ("blobs", `List (List.map file files)) ] else []))
    );
  ]

let frames ?(options = default) ?(paths = []) ~(files : Style.file list) docs =
  if docs = [] then Ok []
  else
    let rec send fonts =
      let w = Frame.writer () in
      let request =
        Frame.encode w
          (`Assoc
             (fonts w
             @ [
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
               ]))
      in
      match
        call "the painter" frames_render request (fun v blob ->
            match list "font_names" v with
            | names when names <> [] ->
                `Need
                  ( bool "bytes" v,
                    List.map (function `String name -> name | _ -> malformed "font") names )
            | _ ->
                `Done
                  (paired "docs" docs (list "docs" v)
                  |> List.map (fun ((k, _), x) ->
                      ( k,
                        match opt_str "error" x with
                        | Some e -> Error e
                        | None ->
                            Ok
                              {
                                height = num "height" x;
                                shots =
                                  List.map
                                    (fun s -> (num "scroll" s, blob s "jpeg_blob"))
                                    (list "shots" x);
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
                              } ))))
      with
      | Ok (`Need (load, names)) -> send (font_request load names)
      | Ok (`Done result) -> Ok result
      | Error e -> Error e
    in
    send (fun _ -> [])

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

let%test
    "a picture linked by name paints and prints as the same one inline, at its full size [budget \
     500ms: three screenshots and two prints]" =
  let open Print in
  let base = "https://x.dev/" and width = 1200 and height = 200 in
  let shot ?(files = []) html =
    match frames ~files [ ((), { html; base; width; height }) ] with
    | Ok [ ((), Ok { shots = (_, jpeg) :: _; _ }) ] -> jpeg
    | _ -> failwith "no shot"
  in
  let print ?(files = []) html =
    let doc =
      {
        html;
        base;
        title = "T";
        lang = "en";
        author = "";
        subject = "";
        outline = [];
        previews = [];
      }
    in
    match pdf ~files ~paper:{ px = (1200, 200); pt = (900., 150.) } [ ((), doc) ] with
    | Ok [ ((), Ok p) ] -> p.pdf
    | _ -> failwith "no print"
  in
  (* Stripes finer than a picture shrunk for the checks (480 px wide) can hold. *)
  let picture =
    shot
      {|<!doctype html><html lang=en><body style="margin:0;height:200px;background:repeating-linear-gradient(90deg,#000 0 2px,#fff 2px 4px)">|}
  in
  let page src =
    Printf.sprintf
      {|<!doctype html><html lang=en><body style="margin:0"><section style="height:200px"><img src="%s" alt="" style="display:block;width:1200px;height:200px"></section>|}
      src
  in
  let inline = page ("data:image/jpeg;base64," ^ Lfm_base.Base64.encode picture)
  and linked = page "images/stripes.jpg"
  and files = [ { Style.url = base ^ "images/stripes.jpg"; data = picture } ] in
  shot ~files linked = shot inline && print ~files linked = print inline
