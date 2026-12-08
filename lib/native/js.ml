(* esbuild: every page's JS in one call (native/go/main.go). *)
open Engine

type loader = Js | Ts | Tsx | Jsx
type entry = { id : string; path : string; code : string; loader : loader }
type output = { path : string; code : string }

type result = {
  outputs : output list;
  entries : (string * string) list;
  imports : (string * string list) list;
  inputs : string list;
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

let empty = { outputs = []; entries = []; imports = []; inputs = []; errors = []; warnings = [] }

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
          inputs = (match opt "inputs" v with Some x -> string_list x | None -> []);
          errors = problems "errors" v;
          warnings = problems "warnings" v;
        })

(* ── Tests: through the real archive ── *)

let%fixture write dir f s = Lfm_base.Fs.write_atomic (Filename.concat dir f) s
let%fixture ok = function Ok v -> v | Error e -> failwith e

let%test
    "js: two entries share a chunk; errors and missing imports are located [budget 300ms: esbuild]"
    =
  Lfm_testkit.with_temp_dir "lfm-native" @@ fun tmp ->
  write tmp "shared.js" "export const greet = (n) => 'hi ' + n;";
  let e id code = { id; path = Filename.concat tmp (id ^ ".js"); code; loader = Js } in
  let r =
    ok
      (bundle ~minify:true ~splitting:true ~outdir:(Filename.concat tmp "out") ~root:tmp
         [
           e "a" "import {greet} from './shared.js'; console.log(greet('a'));";
           e "b" "import {greet} from './shared.js'; console.log(greet('b'));";
         ])
  in
  let bad =
    ok
      (bundle ~minify:true ~splitting:true ~outdir:(Filename.concat tmp "out") ~root:tmp
         [ e "c" "const x = ;\nimport y from './nope.js';" ])
  in
  r.errors = []
  && List.length r.entries = 2
  && List.exists (fun (o : output) -> String.starts_with ~prefix:"chunk-" o.path) r.outputs
  &&
  match bad.errors with
  | e1 :: _ -> e1.line = 1 && e1.column > 1 && Filename.basename e1.file = "c.js"
  | [] -> false
