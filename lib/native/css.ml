(* Lightning CSS: every stylesheet of a compile in one call (native/rust/src/css.rs). *)
open Engine

type sheet = { path : string; code : string }
type url = { placeholder : string; url : string; file : string; line : int; column : int }

type result = {
  code : string;
  errors : problem list;
  warnings : problem list;
  inputs : string list;
  urls : url list;
}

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
                inputs =
                  List.map
                    (function `String f -> f | _ -> malformed "CSS import")
                    (list "inputs" x);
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

(* ── Tests: through the real archive ── *)

let%fixture write dir f s = Lfm_base.Fs.write_atomic (Filename.concat dir f) s
let%fixture ok = function Ok v -> v | Error e -> failwith e

let%test
    "css: nesting lowered, imports inlined, minified [budget 300ms: first call warms the engine]" =
  Lfm_testkit.with_temp_dir "lfm-native" @@ fun tmp ->
  write tmp "base.css" "body { margin: 0 }";
  match
    ok
      (bundle ~minify:true ~root:tmp
         [
           ( (),
             {
               path = Filename.concat tmp "page.css";
               code = "@import \"./base.css\";\n.a { color: red; & .b { color: blue } }";
             } );
         ])
  with
  | [ ((), r) ] ->
      r.inputs = [ Filename.concat tmp "base.css" ]
      && r.errors = []
      && r.code = "body{margin:0}.a{color:red}.a .b{color:#00f}"
  | _ -> false

let%test "css: every url() is a placeholder, attributed to the file that wrote it" =
  Lfm_testkit.with_temp_dir "lfm-native" @@ fun tmp ->
  write tmp "fonts.css" "@font-face { font-family: A; src: url(./a.woff2) }";
  match
    ok
      (bundle ~minify:true ~root:tmp
         [
           ( (),
             {
               path = Filename.concat tmp "page.css";
               code = "@import \"./fonts.css\";\n.h { background: url('img/x.png') }";
             } );
         ])
  with
  | [ ((), r) ] -> (
      match
        List.sort compare (List.map (fun (u : url) -> (u.url, Filename.basename u.file)) r.urls)
      with
      | [ ("./a.woff2", "fonts.css"); ("img/x.png", "page.css") ] ->
          List.for_all (fun (u : url) -> Lfm_base.Text.contains r.code u.placeholder) r.urls
      | _ -> false)
  | _ -> false

let%test "css: a problem has the author's line and column; a root-absolute import is refused" =
  match
    ok
      (bundle ~minify:true ~root:"/x"
         [
           (1, { path = "/x/page.css"; code = ".a { color: red }\n.b[ { color: blue }\n" });
           (2, { path = "/x/other.css"; code = "@import \"/etc/x.css\";\u{0000}" });
         ])
  with
  | [ (1, r); (2, root) ] -> (
      (match r.errors @ r.warnings with
        | p :: _ -> p.file = "/x/page.css" && p.line >= 2
        | [] -> false)
      &&
      match root.errors with
      | p :: _ -> Lfm_base.Text.contains p.message "filesystem root"
      | [] -> false)
  | _ -> false
