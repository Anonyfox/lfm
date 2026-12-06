open Lfm_base

external rs_version : unit -> string = "lfm_native_rs_version"
external go_version : unit -> string = "lfm_native_go_version"

(* An engine's answer, still in the engine's memory: read with [answer_sub], given back with
   [answer_release] (or by the GC). *)
type answer

external css_bundle : string -> answer = "lfm_native_css_bundle"
external js_bundle : string -> answer = "lfm_native_js_bundle"
external image_probe : string -> answer = "lfm_native_image_probe"
external image_encode : string -> answer = "lfm_native_image_encode"
external answer_length : answer -> int = "lfm_native_answer_length" [@@noalloc]
external answer_sub : answer -> int -> int -> string = "lfm_native_answer_sub"
external answer_release : answer -> unit = "lfm_native_answer_release" [@@noalloc]

let engines () =
  let go = go_version () in
  ("native", rs_version ())
  ::
  (match String.split_on_char '\n' go with
  | [ go; esbuild ] -> [ ("go", go); ("esbuild", esbuild) ]
  | _ -> [ ("go", go) ])

type problem = { message : string; file : string; line : int; column : int }

(* ── Answers: decoded strictly. A malformed answer, a panic or an engine's own error is an [Error]
   for the caller to report; nothing falls back to an empty default. ── *)

exception Malformed of string

let malformed what = raise (Malformed what)
let fields = function `Assoc l -> l | _ -> malformed "an object was expected"
let opt k v = List.assoc_opt k (fields v)
let req k v = match opt k v with Some x -> x | None -> malformed ("no field " ^ k)
let str k v = match req k v with `String s -> s | _ -> malformed (k ^ " is not a string")
let int k v = match req k v with `Int i -> i | _ -> malformed (k ^ " is not an integer")
let bool k v = match req k v with `Bool b -> b | _ -> malformed (k ^ " is not a boolean")

(* Go writes an empty list as [null] when it is nil; both mean "none". *)
let list k v =
  match opt k v with
  | Some (`List l) -> l
  | Some `Null | None -> []
  | _ -> malformed (k ^ " is not a list")

let opt_str k v = match opt k v with Some (`String s) -> Some s | _ -> None

(* Every engine sends all four fields: file "" and line 0 where it knows no position. *)
let problems k v =
  List.map
    (fun p ->
      {
        message = str "message" p;
        file = str "file" p;
        line = int "line" p;
        column = int "column" p;
      })
    (list k v)

(* ── Framed messages (native/rust/src/util.rs): an 8-byte little-endian header length, a JSON
   header, then a blob area. Code travels as raw bytes in the blob area, named in the header as
   [offset, length] in fields ending in _blob; it is never escaped into JSON. ── *)

module Frame = struct
  let writer () : Buffer.t = Buffer.create 4096

  let blob w s : Json.t =
    let off = Buffer.length w in
    Buffer.add_string w s;
    `List [ `Int off; `Int (String.length s) ]

  (* Assembled in place: the blobs are copied once, from the writer into the request. *)
  let encode w (header : Json.t) =
    let h = Json.to_string header in
    let hn = String.length h in
    let b = Bytes.create (8 + hn + Buffer.length w) in
    Bytes.set_int64_le b 0 (Int64.of_int hn);
    Bytes.blit_string h 0 b 8 hn;
    Buffer.blit w 0 b (8 + hn) (Buffer.length w);
    Bytes.unsafe_to_string b

  (* Bytes a frame is read from: an engine's answer, or (in tests) a string. Each region read is
     copied out once. *)
  type src = { length : int; sub : int -> int -> string }

  let%fixture of_string s = { length = String.length s; sub = String.sub s }
  let of_answer a = { length = answer_length a; sub = answer_sub a }

  (* The header, and a reader of the blobs it names. *)
  let decode { length = n; sub } =
    if n = 0 then Error "there is no answer"
    else if n < 8 then Error "the answer is shorter than its frame header"
    else
      (* Compared as 64 bits before converting: a length past OCaml's int never wraps around. *)
      let h64 = String.get_int64_le (sub 0 8) 0 in
      if Int64.compare h64 0L < 0 || Int64.compare h64 (Int64.of_int (n - 8)) > 0 then
        Error "the answer's header runs past its end"
      else
        let h = Int64.to_int h64 in
        let blobs = 8 + h in
        let room = n - blobs in
        (* Each bound checked on its own, so no sum can overflow. *)
        let blob v k =
          match req k v with
          | `List [ `Int off; `Int len ]
            when off >= 0 && len >= 0 && off <= room && len <= room - off ->
              sub (blobs + off) len
          | _ -> malformed (k ^ " is not a blob in the answer")
        in
        Result.map (fun header -> (header, blob)) (Json.of_string (sub 8 h))
end

(* An answer decoded by [decode] (given the header and its blob reader), or why there is none. *)
let answered engine src decode =
  match Frame.decode src with
  | Error e -> Error (Printf.sprintf "%s answered with an unreadable frame (%s)" engine e)
  | Ok (v, blob) -> (
      (* A header that is JSON but not an object is malformed too: every read is inside the try. *)
      try
        match opt_str "error" v with
        | Some e -> Error (Printf.sprintf "%s failed: %s" engine e)
        | None -> Ok (decode v blob)
      with Malformed what -> Error (Printf.sprintf "%s answered malformed: %s" engine what))

(* One engine call; its answer is given back as soon as it is decoded. *)
let call engine f request decode =
  let a = f request in
  Fun.protect
    ~finally:(fun () -> answer_release a)
    (fun () -> answered engine (Frame.of_answer a) decode)

(* Pair answers with requests by position; a count that differs is a malformed answer. *)
let paired what requests answers =
  if List.length requests <> List.length answers then
    malformed
      (Printf.sprintf "%d %s asked, %d answered" (List.length requests) what (List.length answers));
  List.combine requests answers

module Css = struct
  type sheet = { path : string; code : string }
  type url = { placeholder : string; url : string; file : string; line : int; column : int }
  type result = { code : string; errors : problem list; warnings : problem list; urls : url list }

  let bundle ~minify ~root (sheets : ('k * sheet) list) =
    if sheets = [] then Ok []
    else
      let w = Frame.writer () in
      let request =
        Frame.encode w
          (`Assoc
             [
               ("minify", `Bool minify);
               ("root", `String root);
               ( "sheets",
                 `List
                   (List.map
                      (fun (_, (s : sheet)) ->
                        `Assoc [ ("path", `String s.path); ("code_blob", Frame.blob w s.code) ])
                      sheets) );
             ])
      in
      call "Lightning CSS" css_bundle request (fun v blob ->
          paired "sheets" sheets (list "sheets" v)
          |> List.map (fun ((key, _), x) ->
              ( key,
                {
                  code = blob x "code_blob";
                  errors = problems "errors" x;
                  warnings = problems "warnings" x;
                  urls =
                    List.map
                      (fun u ->
                        {
                          placeholder = str "placeholder" u;
                          url = str "url" u;
                          file = str "file" u;
                          line = int "line" u;
                          column = int "column" u;
                        })
                      (list "urls" x);
                } )))
end

module Js = struct
  type loader = Js | Ts | Tsx | Jsx
  type entry = { id : string; path : string; code : string; loader : loader }
  type output = { path : string; code : string }

  type result = {
    outputs : output list;
    entries : (string * string) list;
    imports : (string * string list) list;
    errors : problem list;
    warnings : problem list;
  }

  let loader_name = function Js -> "js" | Ts -> "ts" | Tsx -> "tsx" | Jsx -> "jsx"

  let enc w (e : entry) =
    `Assoc
      [
        ("id", `String e.id);
        ("path", `String e.path);
        ("code_blob", Frame.blob w e.code);
        ("loader", `String (loader_name e.loader));
      ]

  let empty = { outputs = []; entries = []; imports = []; errors = []; warnings = [] }

  let bundle ~minify ~splitting ~outdir ~root ?(modules = []) (entries : entry list) =
    if entries = [] then Ok empty
    else
      let w = Frame.writer () in
      let request =
        Frame.encode w
          (`Assoc
             [
               ("minify", `Bool minify);
               ("splitting", `Bool splitting);
               ("outdir", `String outdir);
               ("root", `String root);
               ("entries", `List (List.map (enc w) entries));
               ("modules", `List (List.map (enc w) modules));
             ])
      in
      call "esbuild" js_bundle request (fun v blob ->
          let obj k =
            match opt k v with Some (`Assoc l) -> l | Some `Null | None -> [] | _ -> malformed k
          in
          let string_list = function
            | `List l -> List.map (function `String s -> s | _ -> malformed "imports") l
            | `Null -> []
            | _ -> malformed "imports"
          in
          {
            outputs =
              List.map
                (fun x -> { path = str "path" x; code = blob x "code_blob" })
                (list "outputs" v);
            entries =
              List.map
                (fun (k, x) -> match x with `String s -> (k, s) | _ -> malformed "entries")
                (obj "entries");
            imports = List.map (fun (k, x) -> (k, string_list x)) (obj "imports");
            errors = problems "errors" v;
            warnings = problems "warnings" v;
          })
end

module Image = struct
  type format = Jpeg | Png | Webp | Gif | Svg
  type info = { format : format; width : int; height : int; animated : bool; cmyk : bool }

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
          |> List.map (fun ((tag, _), x) ->
              ( tag,
                match opt_str "error" x with
                | Some e -> Error (String.trim e)
                | None ->
                    Ok
                      {
                        format = format_of (str "format" x);
                        width = int "width" x;
                        height = int "height" x;
                        animated = bool "animated" x;
                        cmyk = bool "cmyk" x;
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

  type 'o job = {
    src : string;
    outs : ('o * out) list;
    fonts : string list;
    images : images option;
  }

  let enc_out (o : out) =
    `Assoc
      ([
         ("path", `String o.path);
         ( "kind",
           `String
             (match o.kind with Webp -> "webp" | Jpeg -> "jpeg" | Png -> "png" | Ico -> "ico") );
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
end

(* ── Tests: the engines through the real archives ── *)

let%fixture write dir f s = Fs.write_atomic (Filename.concat dir f) s
let%fixture ok = function Ok v -> v | Error e -> failwith e

let%test
    "css: nesting lowered, imports inlined, minified [budget 300ms: first call warms the engine]" =
  Lfm_testkit.with_temp_dir "lfm-native" @@ fun tmp ->
  write tmp "base.css" "body { margin: 0 }";
  match
    ok
      (Css.bundle ~minify:true ~root:tmp
         [
           ( (),
             {
               Css.path = Filename.concat tmp "page.css";
               code = "@import \"./base.css\";\n.a { color: red; & .b { color: blue } }";
             } );
         ])
  with
  | [ ((), r) ] -> r.errors = [] && r.code = "body{margin:0}.a{color:red}.a .b{color:#00f}"
  | _ -> false

let%test "css: every url() is a placeholder, attributed to the file that wrote it" =
  Lfm_testkit.with_temp_dir "lfm-native" @@ fun tmp ->
  write tmp "fonts.css" "@font-face { font-family: A; src: url(./a.woff2) }";
  match
    ok
      (Css.bundle ~minify:true ~root:tmp
         [
           ( (),
             {
               Css.path = Filename.concat tmp "page.css";
               code = "@import \"./fonts.css\";\n.h { background: url('img/x.png') }";
             } );
         ])
  with
  | [ ((), r) ] -> (
      match
        List.sort compare (List.map (fun (u : Css.url) -> (u.url, Filename.basename u.file)) r.urls)
      with
      | [ ("./a.woff2", "fonts.css"); ("img/x.png", "page.css") ] ->
          List.for_all (fun (u : Css.url) -> Text.contains r.code u.placeholder) r.urls
      | _ -> false)
  | _ -> false

let%test "css: a problem has the author's line and column; a root-absolute import is refused" =
  match
    ok
      (Css.bundle ~minify:true ~root:"/x"
         [
           (1, { Css.path = "/x/page.css"; code = ".a { color: red }\n.b[ { color: blue }\n" });
           (2, { Css.path = "/x/other.css"; code = "@import \"/etc/x.css\";\u{0000}" });
         ])
  with
  | [ (1, r); (2, root) ] -> (
      (match r.errors @ r.warnings with
        | p :: _ -> p.file = "/x/page.css" && p.line >= 2
        | [] -> false)
      && match root.errors with p :: _ -> Text.contains p.message "filesystem root" | [] -> false)
  | _ -> false

let%test
    "js: two entries share a chunk; errors and missing imports are located [budget 300ms: esbuild]"
    =
  Lfm_testkit.with_temp_dir "lfm-native" @@ fun tmp ->
  write tmp "shared.js" "export const greet = (n) => 'hi ' + n;";
  let e id code = { Js.id; path = Filename.concat tmp (id ^ ".js"); code; loader = Js } in
  let r =
    ok
      (Js.bundle ~minify:true ~splitting:true ~outdir:(Filename.concat tmp "out") ~root:tmp
         [
           e "a" "import {greet} from './shared.js'; console.log(greet('a'));";
           e "b" "import {greet} from './shared.js'; console.log(greet('b'));";
         ])
  in
  let bad =
    ok
      (Js.bundle ~minify:true ~splitting:true ~outdir:(Filename.concat tmp "out") ~root:tmp
         [ e "c" "const x = ;\nimport y from './nope.js';" ])
  in
  r.errors = []
  && List.length r.entries = 2
  && List.exists (fun (o : Js.output) -> String.starts_with ~prefix:"chunk-" o.path) r.outputs
  &&
  match bad.errors with
  | e1 :: _ -> e1.line = 1 && e1.column > 1 && Filename.basename e1.file = "c.js"
  | [] -> false

let%fixture fixture f = Filename.concat "testdata" f

let%test "image probe: orientation, profile, alpha, animation, SVG and errors, in order" =
  match
    ok
      (Image.probe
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
      (Image.encode
         [
           {
             src = fixture "oriented.jpg";
             fonts = [];
             images = None;
             outs =
               List.map
                 (fun x -> ((), x))
                 [
                   Image.out ~kind:Webp ~width:20 (o "a-20.webp");
                   Image.out ~kind:Webp ~width:400 (o "a-big.webp");
                   Image.out ~kind:Jpeg ~width:40 ~height:20 ~fit:Cover (o "a.jpg");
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
                   Image.out ~kind:Png ~width:180 (o "touch.png");
                   Image.out ~kind:Ico ~width:32 (o "favicon.ico");
                   Image.out ~kind:Png ~width:512 ~fit:(Pad 0.8) ~background:(255, 255, 255, 255)
                     (o "maskable.png");
                 ];
           };
           {
             src = fixture "broken.jpg";
             fonts = [];
             images = None;
             outs = [ ((), Image.out ~kind:Webp ~width:10 (o "x")) ];
           };
         ])
  in
  (* The sizes as written, read back by the probe. *)
  let dims files =
    match Image.probe (List.map (fun f -> ((), o f)) files) with
    | Ok l -> List.map (function _, Ok (i : Image.info) -> Some (i.width, i.height) | _ -> None) l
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
      && Text.contains (Option.get (Fs.read (fixture "oriented.jpg"))) "SecretCam"
      && List.for_all
           (fun f -> not (Text.contains (Option.get (Fs.read (o f))) "SecretCam"))
           [ "a-20.webp"; "a-big.webp"; "a.jpg" ]
  | _ -> false

let%test "a malformed answer is an error, never an empty default" =
  let framed j = Frame.of_string (Frame.encode (Frame.writer ()) j) in
  Result.is_error
    (answered "test"
       (framed (`Assoc [ ("sheets", `List [ `Assoc [] ]) ]))
       (fun v b -> List.map (fun x -> b x "code_blob") (list "sheets" v)))
  && answered "test" (framed (`Assoc [ ("error", `String "panic: boom") ])) (fun _ _ -> ())
     = Error "test failed: panic: boom"
  && Result.is_error (answered "test" (Frame.of_string "short") (fun _ _ -> ()))
  && Result.is_error (answered "test" (framed (`List [])) (fun _ _ -> ()))
  && Result.is_error (answered "test" (framed `Null) (fun _ _ -> ()))
  && Result.is_error
       (answered "test" (Frame.of_string "\255\255\255\255\255\255\255\127{}") (fun _ _ -> ()))

let%test "an SVG's image files are read beside it and only inside the site [budget 400ms: encoders]"
    =
  Lfm_testkit.with_temp_dir "lfm-svg-href" @@ fun tmp ->
  let site = Filename.concat tmp "site" in
  let card = Filename.concat site "card" in
  Fs.mkdir_p card;
  let png = Option.get (Fs.read (fixture "alpha.png")) in
  Fs.write_atomic (Filename.concat card "photo.png") png;
  Fs.write_atomic (Filename.concat tmp "secret.png") png;
  let svg href =
    Printf.sprintf
      {|<svg xmlns="http://www.w3.org/2000/svg" width="40" height="20"><image href="%s" width="40" height="20"/></svg>|}
      href
  in
  (* The rendered SVG lives elsewhere (the cache); its hrefs still resolve beside the template. *)
  let encode href =
    let src = Filename.concat tmp "rendered.svg" in
    Fs.write_atomic src (svg href);
    match
      Image.encode
        [
          {
            src;
            fonts = [];
            images = Some { base = card; root = site };
            outs = [ ((), Image.out ~kind:Png ~width:40 (Filename.concat tmp "out.png")) ];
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

let%test "an answer is read only inside its bounds, and not at all once given back" =
  let a = image_probe "\x02\x00\x00\x00\x00\x00\x00\x00{}" in
  let n = answer_length a in
  let refused f = match f () with _ -> false | exception Invalid_argument _ -> true in
  n > 8
  && answer_sub a 0 n <> ""
  && refused (fun () -> answer_sub a 1 n)
  && refused (fun () -> answer_sub a (-1) 1)
  && refused (fun () -> answer_sub a 0 max_int)
  &&
  (answer_release a;
   answer_release a;
   answer_length a = 0 && refused (fun () -> answer_sub a 0 1))

let%test "answers nobody released are given back by the GC, from either runtime" =
  let req = "\x02\x00\x00\x00\x00\x00\x00\x00{}" in
  for _ = 1 to 50 do
    ignore (Sys.opaque_identity (image_probe req));
    ignore (Sys.opaque_identity (js_bundle req))
  done;
  Gc.full_major ();
  (* Still callable afterwards: nothing was freed twice or through a runtime it must not enter. *)
  let a = js_bundle req in
  let ok = answer_length a > 8 in
  answer_release a;
  ok

let%test "frame bounds never overflow: huge lengths and offsets are errors" =
  let frame header blobs =
    let h = Json.to_string header in
    let b = Bytes.create 8 in
    Bytes.set_int64_le b 0 (Int64.of_int (String.length h));
    Bytes.to_string b ^ h ^ blobs
  in
  let huge = Bytes.create 8 in
  Bytes.set_int64_le huge 0 Int64.max_int;
  let blob_of s =
    match Frame.decode (Frame.of_string s) with
    | Ok (v, blob) -> ( try Ok (blob v "b") with Malformed m -> Error m)
    | Error e -> Error e
  in
  Result.is_error (Frame.decode (Frame.of_string ""))
  && Result.is_error (Frame.decode (Frame.of_string (Bytes.to_string huge ^ "{}")))
  && Result.is_error (blob_of (frame (`Assoc [ ("b", `List [ `Int max_int; `Int 2 ]) ]) "xy"))
  && Result.is_error (blob_of (frame (`Assoc [ ("b", `List [ `Int 1; `Int max_int ]) ]) "xy"))
  && blob_of (frame (`Assoc [ ("b", `List [ `Int 1; `Int 1 ]) ]) "xy") = Ok "y"

let%test
    "css and js imports stay inside the site; one file under two spellings is one [budget 300ms: \
     esbuild]" =
  Lfm_testkit.with_temp_dir "lfm-bounds" @@ fun tmp ->
  let site = Filename.concat tmp "site" in
  write tmp "outside.css" ".o { color: red }";
  write tmp "outside.js" "export const o = 1;";
  write site "a.css" ".a { color: blue }";
  let css code =
    match
      Css.bundle ~minify:true ~root:site
        [ ((), { Css.path = Filename.concat site "page.css"; code }) ]
    with
    | Ok [ ((), r) ] -> Some r
    | _ -> None
  in
  let escaped =
    match css "@import \"../outside.css\";" with
    | Some r ->
        List.exists (fun (p : problem) -> Text.contains p.message "outside the site") r.errors
    | None -> false
  in
  let once =
    match css "@import \"./a.css\"; @import \"a.css\";" with
    | Some r ->
        r.errors = []
        && List.length (String.split_on_char '#' r.code) = 2
        && Text.contains r.code "color:#00f"
    | None -> false
  in
  (* A symlink inside the site that leads out is outside too: by where it leads, not where it is. *)
  Unix.symlink (Filename.concat tmp "outside.css") (Filename.concat site "link.css");
  Unix.symlink (Filename.concat tmp "outside.js") (Filename.concat site "link.js");
  let linked =
    match css "@import \"./link.css\";" with
    | Some r ->
        List.exists (fun (p : problem) -> Text.contains p.message "outside the site") r.errors
    | None -> false
  in
  let js code =
    match
      Js.bundle ~minify:true ~splitting:false ~outdir:(Filename.concat site "out") ~root:site
        [ { id = "p"; path = Filename.concat site "page.js"; code; loader = Js } ]
    with
    | Ok r -> List.exists (fun (p : problem) -> Text.contains p.message "outside the site") r.errors
    | Error _ -> false
  in
  escaped && once && linked
  && js "import { o } from '../outside.js'; console.log(o);"
  && js "import { o } from './link.js'; console.log(o);"

let%test "probe: CMYK JPEGs flagged; an SVG behind a long prologue; XML that is no SVG refused" =
  Lfm_testkit.with_temp_dir "lfm-probe" @@ fun tmp ->
  let long = Filename.concat tmp "long.svg" and xml = Filename.concat tmp "data.svg" in
  Fs.write_atomic long
    ("<?xml version=\"1.0\"?>\n<!-- " ^ String.make 10_000 'x'
   ^ " -->\n<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"7\" height=\"5\"/>");
  Fs.write_atomic xml "<?xml version=\"1.0\"?>\n<data/>";
  match
    Image.probe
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
    Image.encode
      [
        {
          src = fixture "logo.svg";
          fonts = [ Filename.concat tmp "missing.woff2" ];
          images = None;
          outs = [ ((), Image.out ~kind:Png ~width:32 (Filename.concat tmp "o.png")) ];
        };
      ]
  with
  | Ok [ (_, Error e) ] -> Text.contains e "missing.woff2"
  | _ -> false

let%test "a source over 100 megapixels is refused from its header, nothing decoded" =
  Lfm_testkit.with_temp_dir "lfm-huge" @@ fun tmp ->
  (* A PNG claiming 20000×20000, with an empty IDAT: a header and no pixel data. *)
  let src = Filename.concat tmp "huge.png" in
  Fs.write_atomic src
    "\x89\x50\x4e\x47\x0d\x0a\x1a\x0a\x00\x00\x00\x0d\x49\x48\x44\x52\x00\x00\x4e\x20\x00\x00\x4e\x20\x08\x06\x00\x00\x00\xe3\x70\x46\x39\x00\x00\x00\x00\x49\x44\x41\x54\x35\xaf\x06\x1e\x00\x00\x00\x00\x49\x45\x4e\x44\xae\x42\x60\x82";
  match
    Image.encode
      [
        {
          Image.src;
          fonts = [];
          images = None;
          outs = [ ((), Image.out ~kind:Png ~width:16 (Filename.concat tmp "o.png")) ];
        };
      ]
  with
  | Ok [ (_, Error e) ] -> Text.contains e "100 megapixels"
  | _ -> false

let%test "icons at 256 px and up, and boxes far from the source's shape [budget 200ms: encoders]" =
  Lfm_testkit.with_temp_dir "lfm-shapes" @@ fun tmp ->
  (* A 1000×10 strip into square boxes: covered and padded, never an empty or failed image. *)
  let strip = Filename.concat tmp "strip.svg" in
  Fs.write_atomic strip
    "<svg xmlns='http://www.w3.org/2000/svg' width='1000' height='10'><rect width='1000' \
     height='10' fill='#2a6'/></svg>";
  let o f = Filename.concat tmp f in
  match
    Image.encode
      [
        {
          Image.src = strip;
          fonts = [];
          images = None;
          outs =
            [
              ("ico", Image.out ~kind:Ico ~width:256 ~height:256 ~fit:(Pad 1.) (o "big.ico"));
              ("cover", Image.out ~kind:Png ~width:64 ~height:64 ~fit:Cover (o "cover.png"));
              ("pad", Image.out ~kind:Png ~width:64 ~height:64 ~fit:(Pad 1.) (o "pad.png"));
            ];
        };
      ]
  with
  | Ok [ (_, Ok l) ] -> (
      List.for_all (fun (_, r) -> r = Ok ()) l
      (* An ICO's width and height bytes hold 0 for 256. *)
      && (match Fs.read (o "big.ico") with
        | Some b -> String.length b > 22 && b.[6] = '\000' && b.[7] = '\000'
        | None -> false)
      &&
      match Image.probe [ ((), o "cover.png"); ((), o "pad.png") ] with
      | Ok [ (_, Ok c); (_, Ok p) ] -> (c.width, c.height, p.width, p.height) = (64, 64, 64, 64)
      | _ -> false)
  | _ -> false

let%test "encoded files are read-only, so a hard-linked output cannot change the cache" =
  Lfm_testkit.with_temp_dir "lfm-ro" @@ fun tmp ->
  let out = Filename.concat tmp "a.png" in
  match
    Image.encode
      [
        {
          src = fixture "logo.svg";
          fonts = [];
          images = None;
          outs = [ ((), Image.out ~kind:Png ~width:16 out) ];
        };
      ]
  with
  | Ok [ (_, Ok [ (_, Ok ()) ]) ] -> (Unix.stat out).st_perm land 0o222 = 0
  | _ -> false

let%test
    "a variant that cannot be written is the disk's failure; a source that cannot be read, the \
     image's" =
  Lfm_testkit.with_temp_dir "lfm-unwritable" @@ fun tmp ->
  (* A file where the output's folder should be: no permissions needed, so it holds under root. *)
  Fs.write_atomic (Filename.concat tmp "blocked") "";
  Fs.write_atomic (Filename.concat tmp "junk.png") "not a picture";
  let job src out =
    { Image.src; fonts = []; images = None; outs = [ ((), Image.out ~kind:Png ~width:16 out) ] }
  in
  match
    Image.encode
      [
        job (fixture "logo.svg") (Filename.concat tmp "blocked/a.png");
        job (Filename.concat tmp "junk.png") (Filename.concat tmp "b.png");
      ]
  with
  | Ok [ (_, Ok [ (_, Error (Image.Not_written _)) ]); (_, Error _) ] -> true
  | _ -> false

let%test "a colour profile is applied: the same pixels in P3 and untagged encode differently" =
  Lfm_testkit.with_temp_dir "lfm-icc" @@ fun tmp ->
  let enc src name =
    let out = Filename.concat tmp name in
    match
      Image.encode
        [ { src; fonts = []; images = None; outs = [ ((), Image.out ~kind:Png ~width:64 out) ] } ]
    with
    | Ok [ (_, Ok [ (_, Ok ()) ]) ] -> Fs.read out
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
    Fs.write_atomic p s;
    p
  in
  let turned = file "a.jpg" (jpeg_markers ~orientation:6 ~w:40 ~h:30) in
  let upright = file "b.jpg" (jpeg_markers ~orientation:1 ~w:40 ~h:30) in
  let cut = file "c.jpg" (String.sub (jpeg_markers ~orientation:1 ~w:40 ~h:30) 0 20) in
  match Image.probe [ (1, turned); (2, upright); (3, cut) ] with
  | Ok [ (_, Ok a); (_, Ok b); (_, Error _) ] ->
      (a.width, a.height) = (30, 40) && (b.width, b.height) = (40, 30)
  | _ -> false

let%test "every engine answers a malformed request with an error frame, never a crash" =
  let engines = [ css_bundle; js_bundle; image_probe; image_encode ] in
  let answer engine req =
    let a = engine req in
    Fun.protect ~finally:(fun () -> answer_release a) (fun () -> Frame.decode (Frame.of_answer a))
  in
  let is_error = function Ok (v, _) -> opt_str "error" v <> None | Error _ -> false in
  List.for_all
    (fun req -> List.for_all (fun e -> is_error (answer e req)) engines)
    [ ""; "abc"; "\xff\xff\xff\xff\xff\xff\xff\x7f{}"; "\x02\x00\x00\x00\x00\x00\x00\x00[]" ]
  (* {} is a request with nothing in it: some engines answer it empty, all with a readable frame. *)
  && List.for_all (fun e -> Result.is_ok (answer e "\x02\x00\x00\x00\x00\x00\x00\x00{}")) engines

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
      Fs.write_atomic p bytes;
      match Image.probe [ ((), p) ] with Ok [ _ ] -> true | Ok _ | Error _ -> false)
