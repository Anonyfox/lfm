(* esbuild: one entry per page (native/go/main.go). *)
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

open Lfm_base

(* Resolve the nearest existing ancestor. Rendered entries need not exist. *)
let real path = try Some (Fs.realpath path) with Unix.Unix_error _ -> None

let rec canonical path =
  match real path with
  | Some actual -> actual
  | None ->
      let parent = Filename.dirname path in
      if parent = path then path else Filename.concat (canonical parent) (Filename.basename path)

(* esbuild also reads directory entries while resolving extensionless imports
   and package manifests. Its own resolver selects the files to request. *)
let resolve ~root name =
  match (Text.drop_prefix ~prefix:"dir:" name, Text.drop_prefix ~prefix:"real:" name) with
  (* esbuild walks down from /. Only the next component on the way to
     the site exists above it. Host npm/config files are never inputs. *)
  | Some dir, _ when dir <> root && Fs.is_under ~dir root ->
      let next = List.hd (String.split_on_char '/' (Fs.relative ~base:dir root)) in
      `Data
        (Some (Json.to_string (`List [ `Assoc [ ("name", `String next); ("dir", `Bool true) ] ])))
  | Some dir, _ when not (Fs.is_under ~dir:root dir) -> `Data None
  | Some dir, _ ->
      let entry (e : Fs.entry) =
        let path = Filename.concat dir e.name in
        let link = if e.kind = Link then real path else None in
        let directory = e.kind = Dir || (e.kind = Link && Fs.directory path) in
        `Assoc
          ([ ("name", `String e.name); ("dir", `Bool directory) ]
          @ Option.fold ~none:[] ~some:(fun p -> [ ("link", `String p) ]) link)
      in
      `Data
        (Option.map
           (fun names -> Json.to_string (`List (List.map entry names)))
           (Fs.list ~follow:false dir))
  | _, Some file -> `Data (real file)
  | _ -> (
      match Text.drop_prefix ~prefix:"canonical:" name with
      | Some file -> `Data (Some (canonical file))
      | None -> Resource.resolve ~root name)

(* [e] with its path as esbuild reads it: absolute, through the nearest existing ancestor. *)
let canonical_entry (e : entry) = { e with path = canonical (Fs.absolute e.path) }

let enc w (e : entry) =
  `Assoc
    [
      ("id", `String e.id);
      ("path", `String e.path);
      ("code_blob", Frame.blob w e.code);
      ("loader", `String (loader_name e.loader));
    ]

let empty = { outputs = []; entries = []; imports = []; inputs = []; errors = []; warnings = [] }

let bundle ~minify ~splitting ?(public = "") ~outdir ~root ?(modules = []) (entries : entry list) =
  if entries = [] then Ok empty
  else
    let root = canonical (Fs.absolute root) in
    let entries = List.map canonical_entry entries and modules = List.map canonical_entry modules in
    let build w =
      [
        ("cwd", `String (Fs.absolute "."));
        ("minify", `Bool minify);
        ("splitting", `Bool splitting);
        ("outdir", `String outdir);
        ("public", `String public);
        ("root", `String root);
        ("entries", `List (List.map (enc w) entries));
        ("modules", `List (List.map (enc w) modules));
      ]
    in
    (* Supply in the first frame what esbuild lists before it reads anything: the synthetic parent
       chain, so an absolute site path costs no additional requests as it gets deeper, and each
       entry's directory. Asked for, they cost a build of their own. *)
    let rec parents names path =
      let parent = Filename.dirname path in
      if parent = path then names else parents (("dir:" ^ parent) :: names) parent
    in
    let initial =
      List.sort_uniq String.compare
        (parents [] root @ List.map (fun (e : entry) -> "dir:" ^ Filename.dirname e.path) entries)
    in
    Resource.call ~resolve ~initial ~root "esbuild" js_bundle build (fun v blob ->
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
  Fs.with_temp_tree "lfm-native" @@ fun tmp ->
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

let%test
    "js: resolve a package and its manifest entirely through Fs [budget 300ms: three esbuild \
     bundles]" =
  let open Lfm_base in
  Fs.with_temp_tree "modules" @@ fun root ->
  let pkg = Filename.concat root "node_modules/example" in
  let select file = write pkg "package.json" (Printf.sprintf {|{"main":"%s.js"}|} file) in
  write pkg "one.js" "export default 11";
  write pkg "two.js" "export default 22";
  let entry =
    {
      id = "app";
      path = Filename.concat root "app.js";
      loader = Js;
      code = "import x from 'example'; console.log(x)";
    }
  in
  let build () =
    let r =
      ok (bundle ~root ~outdir:(Filename.concat root "out") ~minify:true ~splitting:false [ entry ])
    in
    assert (r.errors = []);
    (List.hd r.outputs).code
  in
  let memo = Stage.create () and calls = ref 0 in
  let warm () =
    Stage.run ~scope:root ~ambient:"same" (fun () ->
        Stage.get memo root () (fun () ->
            incr calls;
            build ()))
  in
  select "one";
  let a = warm () in
  assert (warm () = a && !calls = 1);
  select "two";
  let b = warm () in
  a <> b && b = build () && !calls = 2

let%test
    "js: an imported image is its URL under public, shipped once and only when used; without \
     public, a data: URL [budget 300ms: two esbuild bundles]" =
  Fs.with_temp_tree "lfm-native" @@ fun tmp ->
  write tmp "Hero Shot.webp" "RIFF\x00\xff";
  write tmp "unused.png" "PNG";
  let run public =
    ok
      (bundle ~minify:true ~splitting:true ?public ~outdir:(Filename.concat tmp "out") ~root:tmp
         [
           {
             id = "p";
             path = Filename.concat tmp "p.js";
             loader = Js;
             code =
               "import hero from './Hero Shot.webp'; import x from './unused.png'; document.title \
                = hero";
           };
         ])
  in
  let r = run (Some "/shop/_assets/") and inline = run None in
  let code (r : result) =
    (List.find (fun (o : output) -> o.path = List.assoc "p" r.entries) r.outputs).code
  in
  match List.filter (fun (o : output) -> not (Filename.check_suffix o.path ".js")) r.outputs with
  | [ hero ] ->
      hero.code = "RIFF\x00\xff"
      && String.starts_with ~prefix:"hero-shot-" hero.path
      && Filename.check_suffix hero.path ".webp"
      && Text.contains (code r) ("/shop/_assets/" ^ hero.path)
      && List.assoc (List.assoc "p" r.entries) r.imports = [ hero.path ]
      && List.length r.inputs = 2
      && List.length inline.outputs = 1
      && Text.contains (code inline) "data:image/webp;base64,"
  | _ -> false
