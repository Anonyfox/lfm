open Lfm_base
module Img = Lfm_native.Image

let names = [ "cover.jpg"; "cover.jpeg"; "cover.png"; "cover.webp" ]

let find dir =
  List.find_map
    (fun n ->
      let p = Filename.concat (Filename.concat dir "images") n in
      if Sys.file_exists p then Some (n, p) else None)
    names

let probe path =
  match Fs.read path with
  | None -> Error "it cannot be read"
  | Some bytes -> (
      match Img.probe [ ((), path) ] with
      | Ok [ (_, Ok info) ] -> Ok (bytes, info)
      | Ok [ (_, Error e) ] | Error e -> Error e
      | Ok _ -> Error "the probe gave no answer")

let least = (1000, 1600)
let ideal = (1600, 2560)

(* Print covers extend this far beyond the trim on every edge, in inches. *)
let bleed = 0.125
let max_bytes = 5 lsl 20

(* The spine width in inches for a formula (kdp: white paper; lulu) and a page count. *)
let spine formula pages =
  match formula with
  | "lulu" -> (float_of_int pages /. 444.) +. 0.06
  | _ -> float_of_int pages *. 0.002252

(* KDP prints spine text from 79 pages; narrower spines stay blank. *)
let spine_text pages = pages >= 79
let inches (w, h) = (w /. 72., h /. 72.)

(* The front panel of a wrap: the trim with bleed on its three outer edges. *)
let front (tw, th) = (tw +. bleed, th +. (2. *. bleed))
let dpi (pw, ph) (iw, ih) = int_of_float (Float.min (float_of_int pw /. iw) (float_of_int ph /. ih))

let check ~shown ~trim ~paperback found =
  let at ?(rule = Book_rules.cover) msg fix = Rule.at rule shown ~line:1 msg ~fix in
  match found with
  | None ->
      [
        at "The book has no cover: images/cover.jpg or .png."
          "Design it as a page of 1600 by 2560 pixels and shoot it: lfm tools shot cover.html \
           --width 1600 -o images/cover.jpg.";
      ]
  | Some (_, Error e) -> [ at ("The cover cannot be read: " ^ e ^ ".") "Save it as a JPEG or PNG." ]
  | Some (name, Ok (info : Img.info)) ->
      let w, h = (info.width, info.height) in
      let size =
        if w < fst least || h < snd least then
          [
            at
              (Printf.sprintf "The cover %s is %d by %d pixels; stores refuse less than %d by %d."
                 name w h (fst least) (snd least))
              (Printf.sprintf "Shoot it again at %d by %d." (fst ideal) (snd ideal));
          ]
        else if w < fst ideal || h < snd ideal then
          [
            at ~rule:Book_rules.cover_quality
              (Printf.sprintf "The cover %s is %d by %d pixels; stores show %d by %d sharp." name w
                 h (fst ideal) (snd ideal))
              (Printf.sprintf "Shoot it again at %d by %d." (fst ideal) (snd ideal));
          ]
        else []
      in
      let ratio = float_of_int h /. float_of_int w in
      let shape =
        if ratio < 1.45 || ratio > 1.75 then
          [
            at ~rule:Book_rules.cover_quality
              (Printf.sprintf "The cover %s is %.2f times as high as wide; stores expect 1.6." name
                 ratio)
              "Make it 1600 by 2560 pixels: stores crop or pad any other shape.";
          ]
        else []
      in
      let print =
        if not paperback then []
        else
          let need = front (inches trim) in
          let d = dpi (w, h) need in
          if d >= 300 then []
          else
            [
              at ~rule:Book_rules.cover_quality
                (Printf.sprintf "On the paperback the cover prints at %d dpi; print needs 300." d)
                (Printf.sprintf "Shoot it at %.0f by %.0f pixels or more."
                   (Float.ceil (fst need *. 300.))
                   (Float.ceil (snd need *. 300.)));
            ]
      in
      size @ shape @ print

(* The cover every store takes: an RGB JPEG of at most 5 MB, the source itself when it is one. *)
let store path (info : Img.info) bytes =
  let jpeg = match info.format with Img.Jpeg -> true | _ -> false in
  if jpeg && (not info.cmyk) && String.length bytes <= max_bytes then Ok bytes
  else
    let tmp = Filename.temp_file "lfm-cover" ".jpg" in
    Fun.protect
      ~finally:(fun () -> try Sys.remove tmp with Sys_error _ -> ())
      (fun () ->
        let rec go quality =
          let job =
            {
              Img.src = path;
              outs = [ ((), Img.out ~quality ~kind:Img.Jpeg ~width:info.width tmp) ];
              fonts = [];
              images = None;
            }
          in
          match Img.encode [ job ] with
          | Ok [ (_, Ok [ (_, Ok ()) ]) ] -> (
              match Fs.read tmp with
              | Some b when String.length b <= max_bytes -> Ok b
              | Some _ when quality > 60. -> go (quality -. 8.)
              | Some _ -> Error "it stays above 5 MB as a JPEG"
              | None -> Error "the JPEG could not be read back")
          | Ok [ (_, Ok [ (_, Error (Img.Bad_image e | Img.Not_written e)) ]) ]
          | Ok [ (_, Error e) ]
          | Error e ->
              Error e
          | Ok _ -> Error "the encoder gave no answer"
        in
        go 92.)

let esc = Lfm_lang.Markdown.Book.escape
let paragraphs md = List.map (fun (b : Lfm_lang.Prose.block) -> b.text) (Lfm_lang.Prose.of_text md)

(* The full paperback cover: back, spine and front side by side, with bleed on every edge. The
   back carries the title, the listing's back cover text and the author, and keeps the lower
   right free for the barcode the printer adds; the spine carries title and author once it is wide
   enough; the front is the cover image. book.css styles .back, .spine and .wrap. *)
let html ~lang ~title ~author ~back ~trim ~spine ~spine_text ~cover ~css:extra =
  let tw, th = inches trim in
  let width = (2. *. bleed) +. (2. *. tw) +. spine and height = th +. (2. *. bleed) in
  let fw, fh = front (tw, th) in
  Printf.sprintf
    "<!DOCTYPE html><html lang=\"%s\"><head><meta charset=\"utf-8\"/><style>%s\n\
     html,body{margin:0;padding:0}\n\
     .wrap{position:relative;width:%.4fin;height:%.4fin;overflow:hidden;background:#f6f2ea;color:#1d1c1a;font-family:\"Lora\",serif}\n\
     .back{position:absolute;left:0;top:0;width:%.4fin;height:%.4fin;box-sizing:border-box;padding:%.4fin \
     .55in 1.9in %.4fin;font-size:10.5pt;line-height:1.45}\n\
     .back .title{font-size:1.5em;font-weight:700;margin:0 0 .8em}\n\
     .back p{margin:0 0 .7em}\n\
     .back .author{margin-top:1.2em;font-style:italic}\n\
     .spine{position:absolute;left:%.4fin;top:0;width:%.4fin;height:%.4fin}\n\
     .spine \
     p{position:absolute;left:50%%;top:50%%;margin:0;white-space:nowrap;font-size:%.1fpt;transform:translate(-50%%,-50%%) \
     rotate(90deg)}\n\
     .front{position:absolute;left:%.4fin;top:0;width:%.4fin;height:%.4fin;overflow:hidden}\n\
     .front img{display:block;width:100%%;height:100%%;object-fit:cover}\n\
     %s</style></head><body><section class=\"wrap nonumber\">\n\
     <div class=\"back\"><p class=\"title\">%s</p>%s<p class=\"author\">%s</p></div>\n\
     <div class=\"spine\">%s</div>\n\
     <div class=\"front\"><img src=\"images/%s\" alt=\"\"/></div>\n\
     </section></body></html>"
    lang (Pages.font_face ()) width height (tw +. bleed) height (bleed +. 0.55) (bleed +. 0.55)
    (bleed +. tw) spine height
    (Float.min 14. (spine *. 72. *. 0.45))
    (bleed +. tw +. spine)
    fw fh extra (esc title)
    (String.concat "" (List.map (fun p -> "<p>" ^ esc p ^ "</p>") (paragraphs back)))
    (esc author)
    (if spine_text then Printf.sprintf "<p>%s \xc2\xb7 %s</p>" (esc title) (esc author) else "")
    cover

let wrap ~lang ~title ~author ~back ~trim ~pages ~formula ~cover ~base ~css =
  let s = spine formula pages in
  let tw, th = trim in
  let size = ((2. *. bleed *. 72.) +. (2. *. tw) +. (s *. 72.), th +. (2. *. bleed *. 72.)) in
  match
    Lfm_native.Print.book
      ~html:
        (html ~lang ~title ~author ~back ~trim ~spine:s ~spine_text:(spine_text pages) ~cover ~css)
      ~base ~lang ~title ~author ~size
      ~margins:{ Lfm_native.Print.top = 0.; bottom = 0.; inner = 0.; outer = 0. }
      ~profile:`Screen ~numbers:false ()
  with
  | Ok b when b.pages = 1 -> Ok (b.pdf, s)
  | Ok b -> Error (Printf.sprintf "the cover ran over %d pages" b.pages)
  | Error e -> Error e

(* ── Tests ── *)

let%test "spine widths follow KDP's white paper and Lulu's formula" =
  Float.abs (spine "kdp" 200 -. 0.4504) < 1e-6
  && Float.abs (spine "lulu" 222 -. 0.56) < 1e-6
  && spine_text 79
  && not (spine_text 78)

let%test "a print cover needs 300 dpi over the front panel with its bleed" =
  dpi (1600, 2560) (front (inches (360., 576.))) = 310
  && dpi (1600, 2560) (front (inches (432., 648.))) < 300

let%test
    "too small to sell is book.cover's error; soft or off-shape is book.cover-quality's warning" =
  let rules ?(paperback = false) w h =
    List.map
      (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule)
      (check ~shown:"images" ~trim:(432., 648.) ~paperback
         (Some
            ( "cover.png",
              Ok
                {
                  Img.format = Img.Png;
                  width = w;
                  height = h;
                  animated = false;
                  cmyk = false;
                  provenance = Lfm_native.Provenance.Unknown;
                } )))
  in
  rules 800 1280 = [ "book.cover" ]
  && rules 1200 1920 = [ "book.cover-quality" ]
  && rules 1600 1600 = [ "book.cover-quality"; "book.cover-quality" ]
  && rules 1600 2560 = []
  && rules ~paperback:true 1600 2560 = [ "book.cover-quality" ]

let%test "back cover text keeps its paragraphs" =
  paragraphs "One line\nand more.\n\n\nTwo." = [ "One line and more."; "Two." ]
