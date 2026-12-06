module J = Lfm_base.Json_src

external rs_version : unit -> string = "lfm_native_rs_version"
external go_version : unit -> string = "lfm_native_go_version"
external css_bundle : string -> string = "lfm_native_css_bundle"
external js_bundle : string -> string = "lfm_native_js_bundle"
external image_probe : string -> string = "lfm_native_image_probe"
external image_encode : string -> string = "lfm_native_image_encode"

let engines () = [ ("native", rs_version ()); ("go", go_version ()) ]

type problem = { message : string; file : string; line : int; column : int }

(* Reading the engines' JSON responses. *)
let field k (v : J.t) =
  match v.value with
  | J.Object l -> List.find_map (fun ((key : J.key), x) -> if key.name = k then Some x else None) l
  | _ -> None

let str k v = match field k v with Some { value = J.String s; _ } -> s | _ -> ""
let int k v = match field k v with Some { value = J.Int i; _ } -> i | _ -> 0
let bool k v = match field k v with Some { value = J.Bool b; _ } -> b | _ -> false
let list k v = match field k v with Some { value = J.Array l; _ } -> l | _ -> []

let strings k v =
  List.filter_map
    (fun (x : J.t) -> match x.value with J.String s -> Some s | _ -> None)
    (list k v)

let problems k v =
  List.map
    (fun p ->
      {
        message = (match str "message" p with "" -> str "text" p | m -> m);
        file = str "file" p;
        line = int "line" p;
        column = int "column" p;
      })
    (list k v)

let parse what s =
  match J.parse ~file:what s with
  | Ok v -> v
  | Error _ ->
      {
        value = J.Object [];
        span =
          {
            start = { line = 1; column = 1; offset = 0 };
            stop = { line = 1; column = 1; offset = 0 };
          };
      }

module Css = struct
  type sheet = { id : string; path : string; code : string }
  type url = { placeholder : string; url : string; file : string; line : int; column : int }

  type result = {
    id : string;
    code : string;
    errors : problem list;
    warnings : problem list;
    imports : string list;
    urls : url list;
  }

  let bundle ~minify (sheets : sheet list) =
    if sheets = [] then []
    else
      let req =
        Lfm_base.Json.to_string
          (`Assoc
             [
               ("minify", `Bool minify);
               ( "sheets",
                 `List
                   (List.map
                      (fun (s : sheet) ->
                        `Assoc
                          [
                            ("id", `String s.id); ("path", `String s.path); ("code", `String s.code);
                          ])
                      sheets) );
             ])
      in
      let r = parse "lightningcss" (css_bundle req) in
      List.map
        (fun x ->
          {
            id = str "id" x;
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
          })
        (list "sheets" r)
end

module Js = struct
  type entry = { id : string; path : string; code : string; loader : string }
  type output = { path : string; code : string }

  type result = {
    outputs : output list;
    entries : (string * string) list;
    imports : (string * string list) list;
    errors : problem list;
    warnings : problem list;
  }

  let enc (e : entry) =
    `Assoc
      [
        ("id", `String e.id);
        ("path", `String e.path);
        ("code", `String e.code);
        ("loader", `String e.loader);
      ]

  let bundle ~minify ~splitting ~outdir ?(modules = []) (entries : entry list) =
    if entries = [] then { outputs = []; entries = []; imports = []; errors = []; warnings = [] }
    else
      let req =
        Lfm_base.Json.to_string
          (`Assoc
             [
               ("minify", `Bool minify);
               ("splitting", `Bool splitting);
               ("outdir", `String outdir);
               ("entries", `List (List.map enc entries));
               ("modules", `List (List.map enc modules));
             ])
      in
      let r = parse "esbuild" (js_bundle req) in
      let obj k = match field k r with Some { value = J.Object l; _ } -> l | _ -> [] in
      {
        outputs =
          List.map (fun x -> { path = str "path" x; code = str "code" x }) (list "outputs" r);
        entries =
          List.filter_map
            (fun ((k : J.key), (v : J.t)) ->
              match v.value with J.String s -> Some (k.name, s) | _ -> None)
            (obj "entries");
        imports =
          List.map
            (fun ((k : J.key), (v : J.t)) ->
              ( k.name,
                List.filter_map
                  (fun (x : J.t) -> match x.value with J.String s -> Some s | _ -> None)
                  (match v.value with J.Array l -> l | _ -> []) ))
            (obj "imports");
        errors = problems "errors" r;
        warnings = problems "warnings" r;
      }
end

module Image = struct
  type info = {
    path : string;
    format : string;
    width : int;
    height : int;
    alpha : bool;
    animated : bool;
    error : string;
  }

  let probe files =
    if files = [] then []
    else
      let req =
        Lfm_base.Json.to_string (`Assoc [ ("files", `List (List.map (fun f -> `String f) files)) ])
      in
      let r = parse "image probe" (image_probe req) in
      let got =
        List.map
          (fun x ->
            {
              path = str "path" x;
              format = str "format" x;
              width = int "width" x;
              height = int "height" x;
              alpha = bool "alpha" x;
              animated = bool "animated" x;
              error = String.trim (str "error" x);
            })
          (list "images" r)
      in
      (* A response that lost an entry (it never should) still answers every file. *)
      List.map
        (fun f ->
          match List.find_opt (fun i -> i.path = f) got with
          | Some i -> i
          | None ->
              {
                path = f;
                format = "";
                width = 0;
                height = 0;
                alpha = false;
                animated = false;
                error = "not probed";
              })
        files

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
  type written = { path : string; width : int; height : int; bytes : int; error : string }
  type result = { src : string; width : int; height : int; error : string; outs : written list }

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
    if jobs = [] then []
    else
      let req =
        Lfm_base.Json.to_string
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
      let r = parse "image encoder" (image_encode req) in
      let got = list "jobs" r in
      List.mapi
        (fun i (j : job) ->
          match List.nth_opt got i with
          | Some x ->
              {
                src = j.src;
                width = int "width" x;
                height = int "height" x;
                error = String.trim (str "error" x);
                outs =
                  List.map
                    (fun w ->
                      {
                        path = str "path" w;
                        width = int "width" w;
                        height = int "height" w;
                        bytes = int "bytes" w;
                        error = String.trim (str "error" w);
                      })
                    (list "outs" x);
              }
          | None ->
              {
                src = j.src;
                width = 0;
                height = 0;
                error = "the image encoder did not answer";
                outs = [];
              })
        jobs
end

(* ── Tests: the engines through the real archives ── *)

let tmp =
  let d =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "lfm-native-%d" (Unix.getpid ()))
  in
  (try Sys.mkdir d 0o755 with Sys_error _ -> ());
  d

let write f s = Out_channel.with_open_bin (Filename.concat tmp f) (fun oc -> output_string oc s)

let%test
    "css: nesting lowered, imports inlined, minified [budget 300ms: first call warms the engine]" =
  write "base.css" "body { margin: 0 }";
  match
    Css.bundle ~minify:true
      [
        {
          id = "p";
          path = Filename.concat tmp "page.css";
          code = "@import \"./base.css\";\n.a { color: red; & .b { color: blue } }";
        };
      ]
  with
  | [ r ] ->
      r.errors = []
      && r.code = "body{margin:0}.a{color:red}.a .b{color:#00f}"
      && r.imports = [ Filename.concat tmp "./base.css" ]
  | _ -> false

let%test "css: every url() is a placeholder, attributed to the file that wrote it" =
  write "fonts.css" "@font-face { font-family: A; src: url(./a.woff2) }";
  match
    Css.bundle ~minify:true
      [
        {
          id = "p";
          path = Filename.concat tmp "page.css";
          code = "@import \"./fonts.css\";\n.h { background: url('img/x.png') }";
        };
      ]
  with
  | [ r ] -> (
      match
        List.sort compare (List.map (fun (u : Css.url) -> (u.url, Filename.basename u.file)) r.urls)
      with
      | [ ("./a.woff2", "fonts.css"); ("img/x.png", "page.css") ] ->
          List.for_all
            (fun (u : Css.url) ->
              let n = String.length u.placeholder in
              let rec has i =
                i + n <= String.length r.code
                && (String.sub r.code i n = u.placeholder || has (i + 1))
              in
              has 0)
            r.urls
      | _ -> false)
  | _ -> false

let%test "css: a problem has the author's line and column, as an error or a recovered warning" =
  match
    Css.bundle ~minify:true
      [ { id = "p"; path = "/x/page.css"; code = ".a { color: red }\n.b[ { color: blue }\n" } ]
  with
  | [ r ] -> (
      match r.errors @ r.warnings with
      | p :: _ -> p.file = "/x/page.css" && p.line >= 2
      | [] -> false)
  | _ -> false

let%test
    "js: two entries share a chunk; errors and missing imports are located [budget 300ms: esbuild]"
    =
  write "shared.js" "export const greet = (n) => 'hi ' + n;";
  let e id code = { Js.id; path = Filename.concat tmp (id ^ ".js"); code; loader = "js" } in
  let r =
    Js.bundle ~minify:true ~splitting:true ~outdir:(Filename.concat tmp "out")
      [
        e "a" "import {greet} from './shared.js'; console.log(greet('a'));";
        e "b" "import {greet} from './shared.js'; console.log(greet('b'));";
      ]
  in
  let bad =
    Js.bundle ~minify:true ~splitting:true ~outdir:(Filename.concat tmp "out")
      [ e "c" "const x = ;\nimport y from './nope.js';" ]
  in
  r.errors = []
  && List.length r.entries = 2
  && List.exists
       (fun (o : Js.output) -> String.length o.path > 6 && String.sub o.path 0 6 = "chunk-")
       r.outputs
  &&
  match bad.errors with
  | e1 :: _ -> e1.line = 1 && e1.column > 1 && Filename.basename e1.file = "c.js"
  | [] -> false

let fixture f = Filename.concat "testdata" f

let%test "image probe: orientation, profile, alpha, animation, SVG and errors, in order" =
  match
    Image.probe
      (List.map fixture
         [ "oriented.jpg"; "p3.png"; "alpha.png"; "anim.gif"; "logo.svg"; "broken.jpg"; "nope.png" ])
  with
  | [ o; p; a; g; s; b; n ] ->
      (o.format, o.width, o.height) = ("jpeg", 30, 60)
      && (p.format, p.width, p.height, p.alpha) = ("png", 64, 48, false)
      && a.alpha && g.animated && (not o.animated)
      && (s.format, s.width, s.height) = ("svg", 32, 32)
      && b.error <> "" && n.error <> "" && n.format = ""
  | _ -> false

let%test "image encode: one decode, every variant written, sizes reported [budget 400ms: encoders]"
    =
  let out = Filename.concat tmp "img" in
  let o name = Filename.concat out name in
  let r =
    Image.encode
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
      ]
  in
  match r with
  | [ a; s; b ] ->
      let dims (w : Image.written) = (w.width, w.height) in
      (a.width, a.height) = (30, 60)
      && List.map dims a.outs = [ (20, 40); (30, 60); (40, 20) ]
      && List.for_all (fun (w : Image.written) -> w.error = "" && w.bytes > 0) (a.outs @ s.outs)
      && List.map dims s.outs = [ (180, 180); (32, 32); (512, 512) ]
      && List.for_all (fun (w : Image.written) -> Sys.file_exists w.path) (a.outs @ s.outs)
      && b.error <> ""
      && (not (Sys.file_exists (o "x")))
      (* Metadata is dropped: the camera's make is in the source and in no output. *)
      &&
      let has s file =
        let b = In_channel.with_open_bin file In_channel.input_all in
        let n = String.length s in
        let rec go i = i + n <= String.length b && (String.sub b i n = s || go (i + 1)) in
        go 0
      in
      has "SecretCam" (fixture "oriented.jpg")
      && List.for_all (fun (w : Image.written) -> not (has "SecretCam" w.path)) a.outs
  | _ -> false
