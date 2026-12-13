(* lfm tools shot (rewrite/tools.md): screenshots without a browser. The full page at phone, tablet
   and desktop width by default, painted as a visitor leaves it after scrolling through; or with
   --scroll every screen of the scroll. *)
open Lfm_base
module F = Lfm_compile.Foreign
module P = Lfm_native.Paint

type width = { label : string; w : int; h : int }

let phone = { label = "phone"; w = 390; h = 844 }
let tablet = { label = "tablet"; w = 768; h = 1024 }
let desktop = { label = "desktop"; w = 1440; h = 900 }

(* "phone,1280": the named screens, or a width in pixels with the height of the nearest screen. *)
let parse_widths spec =
  List.fold_left
    (fun acc part ->
      match acc with
      | Error _ -> acc
      | Ok l -> (
          match String.lowercase_ascii (String.trim part) with
          | "phone" | "mobile" -> Ok (l @ [ phone ])
          | "tablet" -> Ok (l @ [ tablet ])
          | "desktop" -> Ok (l @ [ desktop ])
          | p -> (
              let p =
                if String.ends_with ~suffix:"px" p then String.sub p 0 (String.length p - 2) else p
              in
              match int_of_string_opt p with
              | Some n when n >= 200 && n <= 3840 ->
                  let h = if n < 600 then 844 else if n < 1200 then 1024 else 900 in
                  Ok (l @ [ { label = string_of_int n; w = n; h } ])
              | _ ->
                  Error
                    (Printf.sprintf
                       "%s is not a width: use phone, tablet, desktop or pixels from 200 to 3840."
                       (Text.quote (String.trim part))))))
    (Ok [])
    (List.filter (fun p -> String.trim p <> "") (String.split_on_char ',' spec))

let format_of path =
  match String.lowercase_ascii (Filename.extension path) with
  | ".jpg" | ".jpeg" -> Some `Jpeg
  | ".webp" -> Some `Webp
  | ".png" -> Some `Png
  | _ -> None

let ext = function `Png -> ".png" | `Jpeg -> ".jpg" | `Webp -> ".webp"

(* A page's place under the output folder: its path, without index.html. *)
let page_dir ~many (p : F.page) =
  if not many then ""
  else
    let f = p.file in
    let d =
      if Filename.basename f = "index.html" then Filename.dirname f else Filename.remove_extension f
    in
    if d = "." then "" else d

(* ── The run, stage by stage ── *)

(* Where the images go, decided before any is painted: a mistake costs nothing. *)
let target_of ~several out =
  let one_image = "Name a folder with -o (shots/), or give one --width without --scroll." in
  match out with
  | None ->
      Error
        [
          Rule.report Tool_rules.output "Screenshots are images, and -o does not say where they go."
            ~fix:"Add -o shots/ for a folder, -o page.png for one image, or -o - to pipe one on.";
        ]
  | Some "-" when several ->
      Error
        [
          Rule.report Tool_rules.output "-o - takes one image, and this makes several."
            ~fix:"Give one --width without --scroll, or name a folder with -o.";
        ]
  | Some "-" -> Ok (`Stdout (match format_of "" with Some f -> f | None -> `Png))
  | Some o when (not (Sys.file_exists o && Sys.is_directory o)) && format_of o <> None ->
      if several then
        Error
          [
            Rule.report Tool_rules.output
              (Printf.sprintf "%s names one image, and this makes several." o)
              ~fix:one_image;
          ]
      else Ok (`File (o, Option.get (format_of o)))
  | Some o
    when (not (Sys.file_exists o))
         && Filename.extension o <> ""
         && not (String.ends_with ~suffix:"/" o) ->
      Error
        [
          Rule.report Tool_rules.output
            (Printf.sprintf "%s is no image format lfm writes." (Filename.extension o))
            ~fix:"End the file name in .png, .jpg or .webp, or name a folder.";
        ]
  | Some o -> Ok (`Dir o)

(* One painter call per width, every page of it painted in parallel. *)
let paint ~scroll ~dark ~reduced ~scripts ?scale ~format (site : F.site) widths =
  List.map
    (fun w ->
      let options =
        {
          P.frames = scroll;
          full = not scroll;
          scale = (match scale with Some s -> s | None -> if w.w < 600 then 2. else 1.);
          dark;
          reduced;
          scripts;
          format;
          limit = 0;
        }
      in
      ( w,
        P.frames ~options ~paths:site.paths ~files:site.styles
          (List.map
             (fun (p : F.page) ->
               (p, { P.html = p.bytes; base = p.served; width = w.w; height = w.h }))
             site.pages) ))
    widths

let engine_errors painted =
  let failed m =
    Rule.report Lfm_compile.Compile_rules.engine m ~fix:"Report this to lfm with the page."
  in
  List.concat_map
    (fun (_, r) ->
      match r with
      | Error e -> [ failed ("The painter failed: " ^ e) ]
      | Ok l ->
          List.filter_map
            (fun ((p : F.page), x) ->
              match x with
              | Error e -> Some (failed (Printf.sprintf "The painter failed on %s: %s" p.file e))
              | Ok _ -> None)
            l)
    painted

(* Every image with where it goes: (page, width, path, bytes, the full page's facts). *)
let images_of ~scroll ~many ~format target painted =
  List.concat_map
    (fun (w, r) ->
      match r with
      | Error _ -> []
      | Ok l ->
          List.concat_map
            (fun ((p : F.page), x) ->
              match x with
              | Error _ -> []
              | Ok (f : P.frames) -> (
                  let place name =
                    match target with
                    | `Dir d -> Filename.concat (Filename.concat d (page_dir ~many p)) name
                    | `File (o, _) -> o
                    | `Stdout _ -> "-"
                  in
                  if scroll then
                    List.map
                      (fun (s, jpeg) ->
                        (p, w, place (Printf.sprintf "%s-%05.0f.jpg" w.label s), jpeg, None))
                      f.shots
                  else
                    match f.full with
                    | Some full -> [ (p, w, place (w.label ^ ext format), full.image, Some full) ]
                    | None -> []))
            l)
    painted

(* Pages taller than the format holds; and what lfm's engine does not draw exactly yet, as lfm check
   names it. *)
let warnings ~par ~many (site : F.site) images =
  ( List.filter_map
      (fun ((p : F.page), w, _, _, full) ->
        match full with
        | Some (x : P.full) when x.cut ->
            Some
              (Rule.report Tool_rules.shot
                 (Printf.sprintf
                    "%s at %s is taller than the format holds, and is cut at %d pixels."
                    (if many then p.file else "The page")
                    w.label x.height)
                 ~fix:"Write it as .png or .jpg (65,520 pixels), or at --scale 1.")
        | _ -> None)
      images,
    List.filter_map
      (fun (d : Diagnostic.t) ->
        if Rule_id.to_string d.rule = "layout.unverified" then
          Some
            (Rule.report Tool_rules.shot ?at:d.location
               ("Not drawn exactly yet: " ^ d.message)
               ~fix:d.fix)
        else None)
      (F.check ~par site) )

(* The lines between the headline and the findings: each image, or each width's frame count. *)
let summary ~scroll ~many painted images =
  if scroll then
    List.map
      (fun (w, r) ->
        let frames (_, x) =
          match x with Ok (f : P.frames) -> List.length f.shots | Error _ -> 0
        in
        let n =
          match r with Ok l -> List.fold_left (fun a x -> a + frames x) 0 l | Error _ -> 0
        in
        Printf.sprintf "%s %d frames" w.label n)
      painted
  else
    List.map
      (fun ((p : F.page), w, path, bytes, full) ->
        Printf.sprintf "%s%s %s%s"
          (if many then p.file ^ "  " else "")
          w.label
          (match full with
          | Some (x : P.full) -> Printf.sprintf "%d×%d px" x.width x.height
          | None -> Filename.basename path)
          (if path = "-" then Printf.sprintf " · %d bytes to stdout" (String.length bytes) else ""))
      images

let image_json ((p : F.page), w, path, _, full) =
  `Assoc
    ([ ("page", `String p.file); ("width", `String w.label); ("path", `String path) ]
    @
    match full with
    | Some (x : P.full) ->
        [ ("pixels", `List [ `Int x.width; `Int x.height ]); ("cut", `Bool x.cut) ]
    | None -> [])

(* A PDF: every page as a reader's viewer shows it, at 96 dpi times [scale]. *)
let is_pdf input =
  String.lowercase_ascii (Filename.extension input) = ".pdf" && not (Input.is_url input)

let pdf_pages ?(scale = 1.) ~t0 ~pipes ~fail ~out input =
  let several = "Name a folder with -o (pages/): this PDF has several pages." in
  match (target_of ~several:false out, Fs.read input) with
  | Error ds, _ -> fail ds "say where the images go with -o"
  | _, None ->
      fail
        [
          Rule.report Tool_rules.input (input ^ " cannot be read.")
            ~fix:"Give the path of a PDF file.";
        ]
        "give lfm tools shot a PDF that exists"
  | Ok target, Some bytes -> (
      let format = match target with `File (_, f) | `Stdout f -> f | `Dir _ -> `Png in
      let sheets = match target with `Dir _ -> true | _ -> false in
      match Lfm_native.Print.pages ~scale ~sheets ~format bytes with
      | Error e ->
          fail
            [
              Rule.report Tool_rules.input (input ^ ": " ^ e) ~fix:"Give lfm tools shot a PDF file.";
            ]
            "give lfm tools shot a PDF it can read"
      | Ok (pages, sheet_images) -> (
          let n = List.length pages in
          let digits = String.length (string_of_int n) in
          let named =
            List.mapi
              (fun i (p : Lfm_native.Print.page) ->
                let path =
                  match target with
                  | `Dir d ->
                      Filename.concat d (Printf.sprintf "page-%0*d%s" digits (i + 1) (ext format))
                  | `File (f, _) -> f
                  | `Stdout _ -> "-"
                in
                (path, p))
              pages
            @ List.mapi
                (fun i (p : Lfm_native.Print.page) ->
                  let path =
                    match target with
                    | `Dir d ->
                        Filename.concat d (Printf.sprintf "sheet-%02d%s" (i + 1) (ext format))
                    | _ -> "-"
                  in
                  (path, p))
                sheet_images
          in
          match target with
          | (`File _ | `Stdout _) when n <> 1 ->
              fail
                [
                  Rule.report Tool_rules.output
                    (Printf.sprintf "%s has %d pages, and -o names one image." input n)
                    ~fix:several;
                ]
                "name a folder with -o"
          | _ ->
              Tool.make ~pipes
                ~body:
                  (List.map
                     (fun (path, (p : Lfm_native.Print.page)) ->
                       Printf.sprintf "%s %d×%d px" (Filename.basename path) p.width p.height)
                     named)
                ~payload:
                  (Tool.Files
                     (List.map (fun (path, (p : Lfm_native.Print.page)) -> (path, p.image)) named))
                (Report.make "tools shot"
                   ~headline:
                     (Printf.sprintf "painted %d page%s of %s in %.0f ms" n
                        (if n = 1 then "" else "s")
                        (Human.relative input)
                        ((Unix.gettimeofday () -. t0) *. 1000.))
                   ~data:
                     [
                       ( "images",
                         `List
                           (List.mapi
                              (fun i (path, (p : Lfm_native.Print.page)) ->
                                `Assoc
                                  [
                                    (if i < n then ("page", `Int (i + 1))
                                     else ("sheet", `Int (i - n + 1)));
                                    ("path", `String path);
                                    ("pixels", `List [ `Int p.width; `Int p.height ]);
                                  ])
                              named) );
                     ]
                   ~next:
                     (if sheet_images = [] then "look at the images"
                      else
                        "look at the sheets, every page together, then at the pages that need a \
                         closer look"))))

let run ~par ?origin ?base ?(widths = [ phone; tablet; desktop ]) ?(scroll = false) ?(dark = false)
    ?(reduced = false) ?(scripts = true) ?scale ?out input =
  let t0 = Unix.gettimeofday () in
  let pipes = out = Some "-" in
  let fail ds next = Tool.failed ~pipes "tools shot" ds ~next in
  if is_pdf input then pdf_pages ?scale ~t0 ~pipes ~fail ~out input
  else
    match target_of ~several:(scroll || List.length widths > 1) out with
    | Error ds -> fail ds "say where the images go with -o"
    | Ok target -> (
        match Input.pages ?origin ?base input with
        | Error ds -> fail ds "give lfm tools shot a page, a folder, a URL or -"
        | Ok (site, notes) ->
            let many = List.length site.pages > 1 in
            let format = match target with `File (_, f) | `Stdout f -> f | `Dir _ -> `Png in
            let painted = paint ~scroll ~dark ~reduced ~scripts ?scale ~format site widths in
            let images = images_of ~scroll ~many ~format target painted in
            let failed = engine_errors painted and cut, gaps = warnings ~par ~many site images in
            let headline =
              Printf.sprintf "%s %s in %.0f ms"
                (if scroll then "painted the scroll of" else "painted")
                (if many then Printf.sprintf "%d pages" (List.length site.pages)
                 else
                   match site.pages with
                   | [ p ] ->
                       if Input.is_url p.file || input = "-" then
                         if input = "-" then "stdin" else p.served
                       else Human.relative input
                   | _ -> input)
                ((Unix.gettimeofday () -. t0) *. 1000.)
            in
            let next =
              if failed <> [] then "report the failure to lfm"
              else if gaps <> [] then
                "look at the named areas in a browser too; everything else is as browsers draw it"
              else "look at the images"
            in
            Tool.make ~pipes
              ~body:(summary ~scroll ~many painted images @ notes)
              ~payload:(Tool.Files (List.map (fun (_, _, path, bytes, _) -> (path, bytes)) images))
              (Report.make "tools shot" ~headline
                 ~findings:(failed @ cut @ gaps)
                 ~data:[ ("images", `List (List.map image_json images)) ]
                 ~next))

(* ── Tests ── *)

let%test "widths by name or in pixels; mistakes say what a width is" =
  (match parse_widths "phone, 1280px,desktop" with
    | Ok [ a; b; c ] ->
        a.w = 390 && b.w = 1280 && b.h = 900 && b.label = "1280" && c.label = "desktop"
    | _ -> false)
  && (match parse_widths "huge" with Error e -> Text.contains e "not a width" | Ok _ -> false)
  && match parse_widths "100" with Error _ -> true | Ok _ -> false

let%test
    "the full page at each width into a folder, phone at 2×; one width into a file of its own \
     format [budget 1500ms: four full pages painted]" =
  Lfm_testkit.with_temp_dir "lfm-tools-shot" (fun dir ->
      let page = Filename.concat dir "p.html" in
      Out_channel.with_open_bin page (fun oc ->
          output_string oc
            "<!doctype html><html lang=en><body style=\"margin:0\"><div \
             style=\"height:100vh;background:#c00\"></div><div \
             style=\"height:600px;background:#00c\"></div>");
      let out = Filename.concat dir "shots" in
      let t = run ~par:Lfm_par.sequential ~out page in
      let size f =
        match Lfm_check.Image_head.read (Option.get (Fs.read f)) with
        | Some { size = Some (w, h); _ } -> (w, h)
        | _ -> (0, 0)
      in
      let wrote = match t.payload with Tool.Files fs -> fs | _ -> [] in
      List.iter
        (fun (p, b) ->
          Fs.mkdir_p (Filename.dirname p);
          Out_channel.with_open_bin p (fun oc -> output_string oc b))
        wrote;
      let one = Filename.concat dir "d.webp" in
      let t2 = run ~par:Lfm_par.sequential ~widths:[ desktop ] ~out:one page in
      List.map fst wrote
      = List.map (Filename.concat out) [ "phone.png"; "tablet.png"; "desktop.png" ]
      && size (Filename.concat out "phone.png") = (780, 2 * (844 + 600))
      && size (Filename.concat out "desktop.png") = (1440, 900 + 600)
      &&
      match t2.payload with
      | Tool.Files [ (p, b) ] -> p = one && String.sub b 8 4 = "WEBP"
      | _ -> false)

let%test
    "a PDF: every page into a folder as a viewer shows it, with its contact sheet; one file only \
     for one page; other bytes refused [budget 300ms: two pages printed and rendered back]" =
  Lfm_testkit.with_temp_dir "lfm-tools-shot-pdf" (fun dir ->
      let html =
        {|<!doctype html><html lang="en"><head><style>body{margin:0;font:14px sans-serif} body>section{width:210mm;height:297mm;padding:6.35mm;box-sizing:border-box}</style></head><body><section><h1>One</h1></section><section><p>Two</p></section></body></html>|}
      in
      let input : Lfm_native.Print.input =
        {
          html;
          base = "https://x.dev/";
          title = "T";
          lang = "en";
          author = "";
          subject = "";
          outline = [];
          previews = [];
        }
      in
      match
        Lfm_native.Print.pdf ~files:[]
          ~paper:{ px = (794, 1123); pt = (595.28, 841.89) }
          [ ((), input) ]
      with
      | Ok [ ((), Ok printed) ] ->
          let pdf = Filename.concat dir "plan.pdf" and junk = Filename.concat dir "junk.pdf" in
          Fs.write_atomic pdf printed.pdf;
          Fs.write_atomic junk "<html>not a pdf</html>";
          let out = Filename.concat dir "pages" in
          let rules (t : Tool.t) =
            List.map (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule) t.report.findings
          in
          let folder = run ~par:Lfm_par.sequential ~out pdf in
          (match folder.payload with
            | Tool.Files [ (a, pa); (b, _); (c, sheet) ] -> (
                a = Filename.concat out "page-1.png"
                && b = Filename.concat out "page-2.png"
                && c = Filename.concat out "sheet-01.png"
                && (match Lfm_check.Image_head.read pa with
                  | Some { size = Some (w, h); _ } -> abs (w - 794) <= 1 && abs (h - 1123) <= 1
                  | _ -> false)
                &&
                (* Two half-size pages side by side on the sheet. *)
                match Lfm_check.Image_head.read sheet with
                | Some { size = Some (w, _); _ } -> w > 794 && w < 900
                | _ -> false)
            | _ -> false)
          && rules (run ~par:Lfm_par.sequential ~out:(Filename.concat dir "one.png") pdf)
             = [ "tools.output" ]
          && rules (run ~par:Lfm_par.sequential ~out junk) = [ "tools.input" ]
      | _ -> false)
