open Lfm_base

external rs_version : unit -> string = "lfm_native_rs_version"
external go_version : unit -> string = "lfm_native_go_version"
external css_bundle : string -> string = "lfm_native_css_bundle"
external js_bundle : string -> string = "lfm_native_js_bundle"
external image_probe : string -> string = "lfm_native_image_probe"
external image_encode : string -> string = "lfm_native_image_encode"

let engines () = [ ("native", rs_version ()); ("go", go_version ()) ]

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

let strings k v =
  List.map (function `String s -> s | _ -> malformed (k ^ " holds a non-string")) (list k v)

let opt_int k v = match opt k v with Some (`Int i) -> i | _ -> 0

let problems k v =
  List.map
    (fun p ->
      {
        message = (match opt_str "message" p with Some m -> m | None -> str "text" p);
        file = Option.value ~default:"" (opt_str "file" p);
        line = opt_int "line" p;
        column = opt_int "column" p;
      })
    (list k v)

(* One engine call: the answer decoded by [decode], or why there is none. *)
let call engine f request decode =
  match Json.of_string (f request) with
  | Error e -> Error (Printf.sprintf "%s answered with unreadable JSON (%s)" engine e)
  | Ok v -> (
      match opt_str "error" v with
      | Some e -> Error (Printf.sprintf "%s failed: %s" engine e)
      | None -> (
          try Ok (decode v)
          with Malformed what -> Error (Printf.sprintf "%s answered malformed: %s" engine what)))

(* Pair answers with requests by position; a count that differs is a malformed answer. *)
let paired what requests answers =
  if List.length requests <> List.length answers then
    malformed
      (Printf.sprintf "%d %s asked, %d answered" (List.length requests) what (List.length answers));
  List.combine requests answers

module Css = struct
  type sheet = { path : string; code : string }
  type url = { placeholder : string; url : string; file : string; line : int; column : int }

  type result = {
    code : string;
    errors : problem list;
    warnings : problem list;
    imports : string list;
    urls : url list;
  }

  let bundle ~minify (sheets : sheet list) =
    if sheets = [] then Ok []
    else
      let request =
        Json.to_string
          (`Assoc
             [
               ("minify", `Bool minify);
               ( "sheets",
                 `List
                   (List.mapi
                      (fun i (s : sheet) ->
                        `Assoc
                          [
                            ("id", `String (string_of_int i));
                            ("path", `String s.path);
                            ("code", `String s.code);
                          ])
                      sheets) );
             ])
      in
      call "Lightning CSS" css_bundle request (fun v ->
          paired "sheets" sheets (list "sheets" v)
          |> List.map (fun (_, x) ->
              {
                code = str "code" x;
                errors = problems "errors" x;
                warnings = problems "warnings" x;
                imports = strings "imports" x;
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
              }))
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

  let enc (e : entry) =
    `Assoc
      [
        ("id", `String e.id);
        ("path", `String e.path);
        ("code", `String e.code);
        ("loader", `String (loader_name e.loader));
      ]

  let empty = { outputs = []; entries = []; imports = []; errors = []; warnings = [] }

  let bundle ~minify ~splitting ~outdir ?(modules = []) (entries : entry list) =
    if entries = [] then Ok empty
    else
      let request =
        Json.to_string
          (`Assoc
             [
               ("minify", `Bool minify);
               ("splitting", `Bool splitting);
               ("outdir", `String outdir);
               ("entries", `List (List.map enc entries));
               ("modules", `List (List.map enc modules));
             ])
      in
      call "esbuild" js_bundle request (fun v ->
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
              List.map (fun x -> { path = str "path" x; code = str "code" x }) (list "outputs" v);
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
  type info = { format : format; width : int; height : int; alpha : bool; animated : bool }

  let format_of = function
    | "jpeg" -> Jpeg
    | "png" -> Png
    | "webp" -> Webp
    | "gif" -> Gif
    | "svg" -> Svg
    | f -> malformed ("unknown format " ^ f)

  let probe files =
    if files = [] then Ok []
    else
      let request =
        Json.to_string (`Assoc [ ("files", `List (List.map (fun f -> `String f) files)) ])
      in
      call "the image probe" image_probe request (fun v ->
          paired "images" files (list "images" v)
          |> List.map (fun (_, x) ->
              match opt_str "error" x with
              | Some e -> Error (String.trim e)
              | None ->
                  Ok
                    {
                      format = format_of (str "format" x);
                      width = int "width" x;
                      height = int "height" x;
                      alpha = bool "alpha" x;
                      animated = bool "animated" x;
                    }))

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

  type job = { src : string; outs : out list; fonts : string list }
  type written = { width : int; height : int; bytes : int }
  type decoded = { width : int; height : int; outs : (written, string) Stdlib.result list }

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
        Json.to_string
          (`Assoc
             [
               ( "jobs",
                 `List
                   (List.map
                      (fun (j : job) ->
                        `Assoc
                          [
                            ("src", `String j.src);
                            ("outs", `List (List.map enc_out j.outs));
                            ("fonts", `List (List.map (fun f -> `String f) j.fonts));
                          ])
                      jobs) );
             ])
      in
      call "the image encoder" image_encode request (fun v ->
          paired "images" jobs (list "jobs" v)
          |> List.map (fun ((j : job), x) ->
              match opt_str "error" x with
              | Some e -> Error (String.trim e)
              | None ->
                  Ok
                    {
                      width = int "width" x;
                      height = int "height" x;
                      outs =
                        paired "variants" j.outs (list "outs" x)
                        |> List.map (fun (_, w) ->
                            match opt_str "error" w with
                            | Some e -> Error (String.trim e)
                            | None ->
                                Ok
                                  {
                                    width = int "width" w;
                                    height = int "height" w;
                                    bytes = int "bytes" w;
                                  });
                    }))
end

(* ── Tests: the engines through the real archives ── *)

let write dir f s = Fs.write_atomic (Filename.concat dir f) s
let ok = function Ok v -> v | Error e -> failwith e

let%test
    "css: nesting lowered, imports inlined, minified [budget 300ms: first call warms the engine]" =
  Fs.with_temp_dir "lfm-native" @@ fun tmp ->
  write tmp "base.css" "body { margin: 0 }";
  match
    ok
      (Css.bundle ~minify:true
         [
           {
             path = Filename.concat tmp "page.css";
             code = "@import \"./base.css\";\n.a { color: red; & .b { color: blue } }";
           };
         ])
  with
  | [ r ] ->
      r.errors = []
      && r.code = "body{margin:0}.a{color:red}.a .b{color:#00f}"
      && r.imports = [ Filename.concat tmp "./base.css" ]
  | _ -> false

let%test "css: every url() is a placeholder, attributed to the file that wrote it" =
  Fs.with_temp_dir "lfm-native" @@ fun tmp ->
  write tmp "fonts.css" "@font-face { font-family: A; src: url(./a.woff2) }";
  match
    ok
      (Css.bundle ~minify:true
         [
           {
             path = Filename.concat tmp "page.css";
             code = "@import \"./fonts.css\";\n.h { background: url('img/x.png') }";
           };
         ])
  with
  | [ r ] -> (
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
      (Css.bundle ~minify:true
         [
           { path = "/x/page.css"; code = ".a { color: red }\n.b[ { color: blue }\n" };
           { path = "/x/other.css"; code = "@import \"/etc/x.css\";" };
         ])
  with
  | [ r; root ] -> (
      (match r.errors @ r.warnings with
        | p :: _ -> p.file = "/x/page.css" && p.line >= 2
        | [] -> false)
      && match root.errors with p :: _ -> Text.contains p.message "filesystem root" | [] -> false)
  | _ -> false

let%test
    "js: two entries share a chunk; errors and missing imports are located [budget 300ms: esbuild]"
    =
  Fs.with_temp_dir "lfm-native" @@ fun tmp ->
  write tmp "shared.js" "export const greet = (n) => 'hi ' + n;";
  let e id code = { Js.id; path = Filename.concat tmp (id ^ ".js"); code; loader = Js } in
  let r =
    ok
      (Js.bundle ~minify:true ~splitting:true ~outdir:(Filename.concat tmp "out")
         [
           e "a" "import {greet} from './shared.js'; console.log(greet('a'));";
           e "b" "import {greet} from './shared.js'; console.log(greet('b'));";
         ])
  in
  let bad =
    ok
      (Js.bundle ~minify:true ~splitting:true ~outdir:(Filename.concat tmp "out")
         [ e "c" "const x = ;\nimport y from './nope.js';" ])
  in
  r.errors = []
  && List.length r.entries = 2
  && List.exists (fun (o : Js.output) -> String.starts_with ~prefix:"chunk-" o.path) r.outputs
  &&
  match bad.errors with
  | e1 :: _ -> e1.line = 1 && e1.column > 1 && Filename.basename e1.file = "c.js"
  | [] -> false

let fixture f = Filename.concat "testdata" f

let%test "image probe: orientation, profile, alpha, animation, SVG and errors, in order" =
  match
    ok
      (Image.probe
         (List.map fixture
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
  | [ Ok o; Ok p; Ok a; Ok g; Ok s; Error _; Error _ ] ->
      (o.format, o.width, o.height) = (Jpeg, 30, 60)
      && (p.format, p.width, p.height, p.alpha) = (Png, 64, 48, false)
      && a.alpha && g.animated && (not o.animated)
      && (s.format, s.width, s.height) = (Svg, 32, 32)
  | _ -> false

let%test "image encode: one decode, every variant written, sizes reported [budget 400ms: encoders]"
    =
  Fs.with_temp_dir "lfm-native" @@ fun tmp ->
  let o name = Filename.concat tmp name in
  let r =
    ok
      (Image.encode
         [
           {
             src = fixture "oriented.jpg";
             fonts = [];
             outs =
               [
                 Image.out ~kind:Webp ~width:20 (o "a-20.webp");
                 Image.out ~kind:Webp ~width:400 (o "a-big.webp");
                 Image.out ~kind:Jpeg ~width:40 ~height:20 ~fit:Cover (o "a.jpg");
               ];
           };
           {
             src = fixture "logo.svg";
             fonts = [];
             outs =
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
             outs = [ Image.out ~kind:Webp ~width:10 (o "x") ];
           };
         ])
  in
  let dims l =
    List.map (function Ok (w : Image.written) -> Some (w.width, w.height) | Error _ -> None) l
  in
  match r with
  | [ Ok a; Ok s; Error _ ] ->
      (a.width, a.height) = (30, 60)
      && dims a.outs = [ Some (20, 40); Some (30, 60); Some (40, 20) ]
      && dims s.outs = [ Some (180, 180); Some (32, 32); Some (512, 512) ]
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
  Result.is_error
    (call "test"
       (fun _ -> "{\"sheets\":[{}]}")
       ""
       (fun v -> List.map (str "code") (list "sheets" v)))
  && call "test" (fun _ -> "{\"error\":\"panic: boom\"}") "" (fun _ -> ())
     = Error "test failed: panic: boom"
  && Result.is_error (call "test" (fun _ -> "not json") "" (fun _ -> ()))
