(* The image engines: probe and encode, each in one call (native/rust/src/image.rs). *)
open Engine

type format = Jpeg | Png | Webp | Gif | Svg

type info = {
  format : format;
  width : int;
  height : int;
  animated : bool;
  cmyk : bool;
  provenance : Provenance.t;
}

let encoder () = rs_version ()

let format_name = function
  | Jpeg -> "jpeg"
  | Png -> "png"
  | Webp -> "webp"
  | Gif -> "gif"
  | Svg -> "svg"

let format_of_name = function
  | "jpeg" -> Some Jpeg
  | "png" -> Some Png
  | "webp" -> Some Webp
  | "gif" -> Some Gif
  | "svg" -> Some Svg
  | _ -> None

let format_of f =
  match format_of_name f with Some x -> x | None -> malformed ("unknown format " ^ f)

let probe files =
  if files = [] then Ok []
  else
    let request =
      Frame.encode (Frame.writer ())
        (`Assoc [ ("files", `List (List.map (fun (_, f) -> `String f) files)) ])
    in
    call "the image probe" image_probe request (fun v _ ->
        paired "images" files (list "images" v)
        |> List.map (fun ((tag, path), x) ->
            ( tag,
              match opt_str "error" x with
              | Some e -> Error (String.trim e)
              | None ->
                  let format = format_of (str "format" x) in
                  Ok
                    {
                      format;
                      width = int "width" x;
                      height = int "height" x;
                      animated = bool "animated" x;
                      cmyk = bool "cmyk" x;
                      (* Metadata segments only: the walk seeks past the image data. *)
                      provenance =
                        (match format with
                        | Jpeg | Png | Webp -> Provenance.of_file path
                        | Gif | Svg -> Provenance.Unknown);
                    } )))

type kind = Webp | Jpeg | Png | Ico
type fit = Scale | Cover | Pad of float

type out = {
  path : string;
  kind : kind;
  width : int;
  height : int;
  fit : fit;
  quality : float;
  background : (int * int * int * int) option;
}

let out ?(height = 0) ?(fit = Scale) ?(quality = 78.) ?background ~kind ~width path =
  { path; kind; width; height; fit; quality; background }

type images = { base : string; root : string }
type failure = Bad_image of string | Not_written of string
type 'o job = { src : string; outs : ('o * out) list; fonts : string list; images : images option }

let enc_out (o : out) =
  `Assoc
    ([
       ("path", `String o.path);
       ( "kind",
         `String (match o.kind with Webp -> "webp" | Jpeg -> "jpeg" | Png -> "png" | Ico -> "ico")
       );
       ("width", `Int o.width);
       ("height", `Int o.height);
       ("fit", `String (match o.fit with Scale -> "scale" | Cover -> "cover" | Pad _ -> "pad"));
       ("quality", `Float o.quality);
     ]
    @ (match o.fit with Pad inset -> [ ("inset", `Float inset) ] | _ -> [])
    @
    match o.background with
    | Some (r, g, b, a) -> [ ("background", `List [ `Int r; `Int g; `Int b; `Int a ]) ]
    | None -> [])

let encode jobs =
  if jobs = [] then Ok []
  else
    let request =
      Frame.encode (Frame.writer ())
        (`Assoc
           [
             ( "jobs",
               `List
                 (List.map
                    (fun (j : _ job) ->
                      `Assoc
                        ([
                           ("src", `String j.src);
                           ("outs", `List (List.map (fun (_, o) -> enc_out o) j.outs));
                           ("fonts", `List (List.map (fun f -> `String f) j.fonts));
                         ]
                        @
                        match j.images with
                        | Some i ->
                            [
                              ( "images",
                                `Assoc [ ("base", `String i.base); ("root", `String i.root) ] );
                            ]
                        | None -> []))
                    jobs) );
           ])
    in
    call "the image encoder" image_encode request (fun v _ ->
        paired "jobs" jobs (list "jobs" v)
        |> List.map (fun ((j : _ job), x) ->
            ( j,
              match opt_str "error" x with
              | Some e -> Error (String.trim e)
              | None ->
                  Ok
                    (paired "variants" j.outs (list "outs" x)
                    |> List.map (fun ((tag, _), w) ->
                        ( tag,
                          match opt_str "error" w with
                          | Some e when opt "write" w = Some (`Bool true) ->
                              Error (Not_written (String.trim e))
                          | Some e -> Error (Bad_image (String.trim e))
                          | None -> Ok () ))) )))

(* ── Tests: through the real archive ── *)

let%fixture ok = function Ok v -> v | Error e -> failwith e
let%fixture fixture f = Filename.concat "testdata" f

let%test "image probe: orientation, profile, alpha, animation, SVG and errors, in order" =
  match
    ok
      (probe
         (List.map
            (fun f -> (f, fixture f))
            [
              "oriented.jpg";
              "p3.png";
              "alpha.png";
              "anim.gif";
              "logo.svg";
              "broken.jpg";
              "nope.png";
            ]))
  with
  | [ (_, Ok o); (_, Ok p); (_, Ok a); (_, Ok g); (_, Ok s); (_, Error _); (_, Error _) ] ->
      (o.format, o.width, o.height) = (Jpeg, 30, 60)
      && (p.format, p.width, p.height) = (Png, 64, 48)
      && a.format = Png && g.animated && (not o.animated)
      && (s.format, s.width, s.height) = (Svg, 32, 32)
  | _ -> false

let%test "image encode: one decode, every variant written, sizes reported [budget 400ms: encoders]"
    =
  Lfm_testkit.with_temp_dir "lfm-native" @@ fun tmp ->
  let o name = Filename.concat tmp name in
  let r =
    ok
      (encode
         [
           {
             src = fixture "oriented.jpg";
             fonts = [];
             images = None;
             outs =
               List.map
                 (fun x -> ((), x))
                 [
                   out ~kind:Webp ~width:20 (o "a-20.webp");
                   out ~kind:Webp ~width:400 (o "a-big.webp");
                   out ~kind:Jpeg ~width:40 ~height:20 ~fit:Cover (o "a.jpg");
                 ];
           };
           {
             src = fixture "logo.svg";
             fonts = [];
             images = None;
             outs =
               List.map
                 (fun x -> ((), x))
                 [
                   out ~kind:Png ~width:180 (o "touch.png");
                   out ~kind:Ico ~width:32 (o "favicon.ico");
                   out ~kind:Png ~width:512 ~fit:(Pad 0.8) ~background:(255, 255, 255, 255)
                     (o "maskable.png");
                 ];
           };
           {
             src = fixture "broken.jpg";
             fonts = [];
             images = None;
             outs = [ ((), out ~kind:Webp ~width:10 (o "x")) ];
           };
         ])
  in
  (* The sizes as written, read back by the probe. *)
  let dims files =
    match probe (List.map (fun f -> ((), o f)) files) with
    | Ok l -> List.map (function _, Ok (i : info) -> Some (i.width, i.height) | _ -> None) l
    | Error _ -> []
  in
  match r with
  | [ (_, Ok a); (_, Ok s); (_, Error _) ] ->
      List.for_all (fun (_, w) -> w = Ok ()) (a @ s)
      && dims [ "a-20.webp"; "a-big.webp"; "a.jpg" ]
         = [ Some (20, 40); Some (30, 60); Some (40, 20) ]
      && dims [ "touch.png"; "maskable.png" ] = [ Some (180, 180); Some (512, 512) ]
      && List.for_all Sys.file_exists
           (List.map o
              [ "a-20.webp"; "a-big.webp"; "a.jpg"; "touch.png"; "favicon.ico"; "maskable.png" ])
      && (not (Sys.file_exists (o "x")))
      (* Metadata is dropped: the camera's make is in the source and in no output. *)
      && Lfm_base.Text.contains (Option.get (Lfm_base.Fs.read (fixture "oriented.jpg"))) "SecretCam"
      && List.for_all
           (fun f -> not (Lfm_base.Text.contains (Option.get (Lfm_base.Fs.read (o f))) "SecretCam"))
           [ "a-20.webp"; "a-big.webp"; "a.jpg" ]
  | _ -> false

let%test "an SVG's image files are read beside it and only inside the site [budget 400ms: encoders]"
    =
  Lfm_testkit.with_temp_dir "lfm-svg-href" @@ fun tmp ->
  let site = Filename.concat tmp "site" in
  let card = Filename.concat site "card" in
  Lfm_base.Fs.mkdir_p card;
  let png = Option.get (Lfm_base.Fs.read (fixture "alpha.png")) in
  Lfm_base.Fs.write_atomic (Filename.concat card "photo.png") png;
  Lfm_base.Fs.write_atomic (Filename.concat tmp "secret.png") png;
  let svg href =
    Printf.sprintf
      {|<svg xmlns="http://www.w3.org/2000/svg" width="40" height="20"><image href="%s" width="40" height="20"/></svg>|}
      href
  in
  (* The rendered SVG lives elsewhere (the cache); its hrefs still resolve beside the template. *)
  let encode href =
    let src = Filename.concat tmp "rendered.svg" in
    Lfm_base.Fs.write_atomic src (svg href);
    match
      encode
        [
          {
            src;
            fonts = [];
            images = Some { base = card; root = site };
            outs = [ ((), out ~kind:Png ~width:40 (Filename.concat tmp "out.png")) ];
          };
        ]
    with
    | Ok [ (_, Ok _) ] -> Ok ()
    | Ok [ (_, Error e) ] -> Error e
    | Ok _ -> Error "shape"
    | Error e -> Error e
  in
  encode "photo.png" = Ok ()
  && Result.is_error (encode "../../secret.png")
  && Result.is_error (encode (Filename.concat tmp "secret.png"))
  && Result.is_error (encode "https://example.com/x.png")
  && Result.is_error (encode "missing.png")

let%test "probe: CMYK JPEGs flagged; an SVG behind a long prologue; XML that is no SVG refused" =
  Lfm_testkit.with_temp_dir "lfm-probe" @@ fun tmp ->
  let long = Filename.concat tmp "long.svg" and xml = Filename.concat tmp "data.svg" in
  Lfm_base.Fs.write_atomic long
    ("<?xml version=\"1.0\"?>\n<!-- " ^ String.make 10_000 'x'
   ^ " -->\n<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"7\" height=\"5\"/>");
  Lfm_base.Fs.write_atomic xml "<?xml version=\"1.0\"?>\n<data/>";
  match
    probe
      [
        ("cmyk", fixture "cmyk.jpg"); ("rgb", fixture "oriented.jpg"); ("long", long); ("xml", xml);
      ]
  with
  | Ok [ (_, Ok c); (_, Ok r); (_, Ok l); (_, Error _) ] ->
      c.cmyk && (not r.cmyk) && (l.format, l.width, l.height) = (Svg, 7, 5)
  | _ -> false

let%test "encode: a font that cannot be read is the job's error [budget 300ms: encoders]" =
  Lfm_testkit.with_temp_dir "lfm-font" @@ fun tmp ->
  match
    encode
      [
        {
          src = fixture "logo.svg";
          fonts = [ Filename.concat tmp "missing.woff2" ];
          images = None;
          outs = [ ((), out ~kind:Png ~width:32 (Filename.concat tmp "o.png")) ];
        };
      ]
  with
  | Ok [ (_, Error e) ] -> Lfm_base.Text.contains e "missing.woff2"
  | _ -> false

let%test "a source over 100 megapixels is refused from its header, nothing decoded" =
  Lfm_testkit.with_temp_dir "lfm-huge" @@ fun tmp ->
  (* A PNG claiming 20000×20000, with an empty IDAT: a header and no pixel data. *)
  let src = Filename.concat tmp "huge.png" in
  Lfm_base.Fs.write_atomic src
    "\x89\x50\x4e\x47\x0d\x0a\x1a\x0a\x00\x00\x00\x0d\x49\x48\x44\x52\x00\x00\x4e\x20\x00\x00\x4e\x20\x08\x06\x00\x00\x00\xe3\x70\x46\x39\x00\x00\x00\x00\x49\x44\x41\x54\x35\xaf\x06\x1e\x00\x00\x00\x00\x49\x45\x4e\x44\xae\x42\x60\x82";
  match
    encode
      [
        {
          src;
          fonts = [];
          images = None;
          outs = [ ((), out ~kind:Png ~width:16 (Filename.concat tmp "o.png")) ];
        };
      ]
  with
  | Ok [ (_, Error e) ] -> Lfm_base.Text.contains e "100 megapixels"
  | _ -> false

let%test "icons at 256 px and up, and boxes far from the source's shape [budget 200ms: encoders]" =
  Lfm_testkit.with_temp_dir "lfm-shapes" @@ fun tmp ->
  (* A 1000×10 strip into square boxes: covered and padded, never an empty or failed image. *)
  let strip = Filename.concat tmp "strip.svg" in
  Lfm_base.Fs.write_atomic strip
    "<svg xmlns='http://www.w3.org/2000/svg' width='1000' height='10'><rect width='1000' \
     height='10' fill='#2a6'/></svg>";
  let o f = Filename.concat tmp f in
  match
    encode
      [
        {
          src = strip;
          fonts = [];
          images = None;
          outs =
            [
              ("ico", out ~kind:Ico ~width:256 ~height:256 ~fit:(Pad 1.) (o "big.ico"));
              ("cover", out ~kind:Png ~width:64 ~height:64 ~fit:Cover (o "cover.png"));
              ("pad", out ~kind:Png ~width:64 ~height:64 ~fit:(Pad 1.) (o "pad.png"));
            ];
        };
      ]
  with
  | Ok [ (_, Ok l) ] -> (
      List.for_all (fun (_, r) -> r = Ok ()) l
      (* An ICO's width and height bytes hold 0 for 256. *)
      && (match Lfm_base.Fs.read (o "big.ico") with
        | Some b -> String.length b > 22 && b.[6] = '\000' && b.[7] = '\000'
        | None -> false)
      &&
      match probe [ ((), o "cover.png"); ((), o "pad.png") ] with
      | Ok [ (_, Ok c); (_, Ok p) ] -> (c.width, c.height, p.width, p.height) = (64, 64, 64, 64)
      | _ -> false)
  | _ -> false

let%test "encoded files are read-only, so a hard-linked output cannot change the cache" =
  Lfm_testkit.with_temp_dir "lfm-ro" @@ fun tmp ->
  let dst = Filename.concat tmp "a.png" in
  match
    encode
      [
        {
          src = fixture "logo.svg";
          fonts = [];
          images = None;
          outs = [ ((), out ~kind:Png ~width:16 dst) ];
        };
      ]
  with
  | Ok [ (_, Ok [ (_, Ok ()) ]) ] -> (Unix.stat dst).st_perm land 0o222 = 0
  | _ -> false

let%test
    "a variant that cannot be written is the disk's failure; a source that cannot be read, the \
     image's" =
  Lfm_testkit.with_temp_dir "lfm-unwritable" @@ fun tmp ->
  (* A file where the output's folder should be: no permissions needed, so it holds under root. *)
  Lfm_base.Fs.write_atomic (Filename.concat tmp "blocked") "";
  Lfm_base.Fs.write_atomic (Filename.concat tmp "junk.png") "not a picture";
  let job src dst =
    { src; fonts = []; images = None; outs = [ ((), out ~kind:Png ~width:16 dst) ] }
  in
  match
    encode
      [
        job (fixture "logo.svg") (Filename.concat tmp "blocked/a.png");
        job (Filename.concat tmp "junk.png") (Filename.concat tmp "b.png");
      ]
  with
  | Ok [ (_, Ok [ (_, Error (Not_written _)) ]); (_, Error _) ] -> true
  | _ -> false

let%test "a colour profile is applied: the same pixels in P3 and untagged encode differently" =
  Lfm_testkit.with_temp_dir "lfm-icc" @@ fun tmp ->
  let enc src name =
    let dst = Filename.concat tmp name in
    match
      encode [ { src; fonts = []; images = None; outs = [ ((), out ~kind:Png ~width:64 dst) ] } ]
    with
    | Ok [ (_, Ok [ (_, Ok ()) ]) ] -> Lfm_base.Fs.read dst
    | _ -> None
  in
  match (enc (fixture "p3.png") "a.png", enc (fixture "p3-plain.png") "b.png") with
  | Some a, Some b -> a <> b
  | _ -> false

(* A JPEG's markers, without any image data: SOI, an APP1 Exif block with this orientation, SOF0
   with this size. The probe reads no further. *)
let%fixture jpeg_markers ~orientation ~w ~h =
  let b = Buffer.create 64 in
  let u16 n =
    Buffer.add_char b (Char.chr (n lsr 8));
    Buffer.add_char b (Char.chr (n land 0xff))
  in
  Buffer.add_string b "\xff\xd8";
  (* APP1: "Exif\0\0", a big-endian TIFF header, IFD0 at 8 with one entry: 0x0112 = orientation. *)
  let tiff = Buffer.create 32 in
  Buffer.add_string tiff "MM\x00\x2a\x00\x00\x00\x08\x00\x01\x01\x12\x00\x03\x00\x00\x00\x01";
  Buffer.add_char tiff '\x00';
  Buffer.add_char tiff (Char.chr orientation);
  Buffer.add_string tiff "\x00\x00\x00\x00\x00\x00";
  Buffer.add_string b "\xff\xe1";
  u16 (2 + 6 + Buffer.length tiff);
  Buffer.add_string b "Exif\x00\x00";
  Buffer.add_buffer b tiff;
  Buffer.add_string b "\xff\xc0";
  u16 11;
  Buffer.add_char b '\x08';
  u16 h;
  u16 w;
  Buffer.add_string b "\x01\x01\x11\x00";
  Buffer.contents b

let%test "the JPEG probe reads markers only: size, quarter turns from EXIF, truncation" =
  Lfm_testkit.with_temp_dir "lfm-jpeg" @@ fun tmp ->
  let file name s =
    let p = Filename.concat tmp name in
    Lfm_base.Fs.write_atomic p s;
    p
  in
  let turned = file "a.jpg" (jpeg_markers ~orientation:6 ~w:40 ~h:30) in
  let upright = file "b.jpg" (jpeg_markers ~orientation:1 ~w:40 ~h:30) in
  let cut = file "c.jpg" (String.sub (jpeg_markers ~orientation:1 ~w:40 ~h:30) 0 20) in
  match probe [ (1, turned); (2, upright); (3, cut) ] with
  | Ok [ (_, Ok a); (_, Ok b); (_, Error _) ] ->
      (a.width, a.height) = (30, 40) && (b.width, b.height) = (40, 30)
  | _ -> false

let%prop "the probe answers random bytes with an error, never a crash [budget 300ms: 200 files]" =
  Fennec_hunt_prop.forall ~count:200
    Fennec_hunt_prop.Gen.(
      oneof
        [
          string;
          map (fun s -> "\xff\xd8" ^ s) string;
          map (fun s -> "\x89PNG\r\n\x1a\n" ^ s) string;
          map (fun s -> "GIF89a" ^ s) string;
          map (fun s -> "<svg" ^ s) string;
        ])
    (fun bytes ->
      Lfm_testkit.with_temp_dir "lfm-probe-prop" @@ fun tmp ->
      let p = Filename.concat tmp "x" in
      Lfm_base.Fs.write_atomic p bytes;
      match probe [ ((), p) ] with Ok [ _ ] -> true | Ok _ | Error _ -> false)
