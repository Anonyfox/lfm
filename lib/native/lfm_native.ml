(* lfm's linked engines (section 10): each in a module of its own over one C boundary (Engine). *)

external width : int -> unit = "lfm_native_width"
external collect : bool -> int = "lfm_native_collect"

let engines () =
  let go = Engine.go_version () in
  ("native", Engine.rs_version ())
  ::
  (match String.split_on_char '\n' go with
  | [ go; esbuild ] -> [ ("go", go); ("esbuild", esbuild) ]
  | _ -> [ ("go", go) ])

type problem = Engine.problem = { message : string; file : string; line : int; column : int }

module Css = Css
module Js = Js
module Image = Image
module Provenance = Provenance
module Html5 = Html5
module Style = Style
module Paint = Paint
module Print = Print
module Script = Script
module Regex = Regex
module Predict = Predict
module Recalc = Recalc
module Xsd = Xsd
module Math = Math
module Bib = Bib
module Deflate = Deflate
module Watch = Watch
module Http = Http

(* ── Tests across engines ── *)

let%fixture write dir f s = Lfm_base.Fs.write_atomic (Filename.concat dir f) s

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
        List.exists
          (fun (p : problem) -> Lfm_base.Text.contains p.message "outside the site")
          r.errors
    | None -> false
  in
  let once =
    match css "@import \"./a.css\"; @import \"a.css\";" with
    | Some r ->
        r.errors = []
        && List.length (String.split_on_char '#' r.code) = 2
        && Lfm_base.Text.contains r.code "color:#00f"
    | None -> false
  in
  (* A symlink inside the site that leads out is outside too: by where it leads, not where it is. *)
  Unix.symlink (Filename.concat tmp "outside.css") (Filename.concat site "link.css");
  Unix.symlink (Filename.concat tmp "outside.js") (Filename.concat site "link.js");
  let linked =
    match css "@import \"./link.css\";" with
    | Some r ->
        List.exists
          (fun (p : problem) -> Lfm_base.Text.contains p.message "outside the site")
          r.errors
    | None -> false
  in
  let js code =
    match
      Js.bundle ~minify:true ~splitting:false ~outdir:(Filename.concat site "out") ~root:site
        [ { id = "p"; path = Filename.concat site "page.js"; code; loader = Js } ]
    with
    | Ok r ->
        List.exists
          (fun (p : problem) -> Lfm_base.Text.contains p.message "outside the site")
          r.errors
    | Error _ -> false
  in
  escaped && once && linked
  && js "import { o } from '../outside.js'; console.log(o);"
  && js "import { o } from './link.js'; console.log(o);"

let%test "every engine answers a malformed request with an error frame, never a crash" =
  let open Engine in
  let engines =
    [
      css_bundle;
      js_bundle;
      image_probe;
      image_encode;
      html5_parse;
      style_compute;
      frames_render;
      pdf_print;
      script_settle;
      regex_scan;
      predict_measure;
      recalc_run;
      xsd_check;
      math_render;
      bib_parse;
      bib_format;
    ]
  in
  let answer engine header =
    let a = engine (Frame.encode (Frame.writer ()) header) in
    Fun.protect ~finally:(fun () -> answer_release a) (fun () -> Frame.decode (Frame.of_answer a))
  in
  let is_error = function Ok (v, _) -> opt_str "error" v <> None | Error _ -> false in
  List.for_all
    (fun req -> List.for_all (fun e -> is_error (answer e req)) engines)
    [ `String "abc"; `List [] ]
  (* {} is a request with nothing in it: some engines answer it empty, all with a readable frame. *)
  && List.for_all (fun e -> Result.is_ok (answer e (`Assoc []))) engines

(* Exercise the engine boundary inside a real memo, without a caller
   predicting its dependencies. Check both the hit and the edited result. *)
let%fixture edit scope file before after render =
  let open Lfm_base in
  let stage = Stage.create () and calls = ref 0 in
  (* A file saved in the tick a run starts in may still change during it: nothing made from it is
     kept. So each run here starts a tick after the write. *)
  let write text =
    Fs.write_atomic file text;
    let s = Option.get (Fs.stamp file) in
    while Fs.clock () <= Float.max s.mtime s.ctime do
      Unix.sleepf 0.001
    done
  in
  let run () =
    Stage.run ~scope ~ambient:(Digest.string "same") @@ fun () ->
    Stage.get stage "doc" () (fun () ->
        incr calls;
        render ())
  in
  write before;
  let original = run () in
  assert (run () = original && !calls = 1);
  write after;
  let warm = run () in
  Stage.forget scope;
  let cold = run () in
  assert (original <> cold);
  warm = cold && !calls = 3

let%fixture card root fonts body =
  let src = Filename.concat root "card.svg" and dst = Filename.concat root "card.png" in
  Lfm_base.Fs.write_atomic src
    ({|<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="64" height="48">|}
   ^ body ^ "</svg>");
  fun () ->
    let job =
      Image.
        {
          src;
          fonts;
          images = Some { base = root; root };
          outs = [ ((), out ~kind:Png ~width:64 dst) ];
        }
    in
    match Image.encode ~emit:Lfm_base.Fs.install [ job ] with
    | Ok [ (_, Ok [ (_, Ok ()) ]) ] ->
        Lfm_base.Fs.observing_with None (fun () -> Lfm_base.Fs.read_exn dst)
    | _ -> failwith "encode"

let%test "warm equals cold after an SVG font edit [budget 200ms: three SVG renders with real fonts]"
    =
  Lfm_testkit.with_temp_dir "lfm-font" @@ fun d ->
  let f = Filename.concat d "face.ttf" in
  let font name = Lfm_base.Fs.read_exn ("../deck/testdata/briefing/fonts/Lora-" ^ name ^ ".ttf") in
  edit d f (font "Regular") (font "Bold")
    (card d [ f ] {|<text x="0" y="32" font-family="Lora" font-size="24">Test</text>|})

let%fixture png name = Lfm_base.Fs.read_exn ("testdata/" ^ name ^ ".png")

let%test "warm equals cold after a linked SVG image edit" =
  Lfm_testkit.with_temp_dir "lfm-link" @@ fun d ->
  edit d (Filename.concat d "x.png") (png "alpha") (png "p3")
    (card d [] {|<image xlink:href="x.png" width="64" height="48"/>|})

let%test "warm equals cold after an imported CSS edit" =
  Lfm_testkit.with_temp_dir "lfm-css" @@ fun root ->
  edit root (Filename.concat root "leaf.css") "a{color:red}" "a{color:blue}" @@ fun () ->
  let sheet = Css.{ path = Filename.concat root "page.css"; code = {|@import "leaf.css";|} } in
  match Css.bundle ~root ~minify:true [ ((), sheet) ] with
  | Ok [ (_, { errors = []; code; _ }) ] -> code
  | _ -> failwith "css"

let%test
    "warm equals cold after a book asset edit [budget 500ms: three paginations and PDF renders]" =
  Lfm_testkit.with_temp_dir "lfm-book" @@ fun base ->
  edit base (Filename.concat base "x.png") (png "alpha") (png "p3") @@ fun () ->
  let html =
    {|<!doctype html><body><section><p>A book</p><img src="x.png" width="64" height="48"></section></body>|}
  in
  let margins = Print.{ top = 24.; bottom = 24.; inner = 24.; outer = 24. } in
  (Result.get_ok
     (Print.book ~base ~html ~lang:"en" ~title:"Book" ~author:"Fox" ~size:(396., 612.) ~margins
        ~profile:`Screen ~numbers:false ()))
    .pdf
