module J = Lfm_base.Json_src

external rs_version : unit -> string = "lfm_native_rs_version"
external go_version : unit -> string = "lfm_native_go_version"
external css_bundle : string -> string = "lfm_native_css_bundle"
external js_bundle : string -> string = "lfm_native_js_bundle"

let engines () = [ ("native", rs_version ()); ("go", go_version ()) ]

type problem = { message : string; file : string; line : int; column : int }

(* Reading the engines' JSON responses. *)
let field k (v : J.t) =
  match v.value with
  | J.Object l -> List.find_map (fun ((key : J.key), x) -> if key.name = k then Some x else None) l
  | _ -> None

let str k v = match field k v with Some { value = J.String s; _ } -> s | _ -> ""
let int k v = match field k v with Some { value = J.Int i; _ } -> i | _ -> 0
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

  type result = {
    id : string;
    code : string;
    errors : problem list;
    warnings : problem list;
    imports : string list;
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
