(* lfm tools icons (rewrite/tools.md): every favicon from one logo, drawn as lfm compile draws a
   site's set (Lfm_compile.Icons), the web manifest, and the <head> tags on stdout. *)
open Lfm_base
module I = Lfm_native.Image
module Icons = Lfm_compile.Icons

let names : string Icons.set =
  {
    ico = "favicon.ico";
    apple = "apple-touch-icon.png";
    png192 = "icon-192.png";
    png512 = "icon-512.png";
    maskable = "icon-maskable-512.png";
  }

let run ?name ~out input =
  let t0 = Unix.gettimeofday () in
  let fail ds next = Tool.failed ~pipes:true "tools icons" ds ~next in
  if not (Sys.file_exists input && not (Sys.is_directory input)) then
    fail
      [
        Rule.report Tool_rules.input (input ^ " is not a file.")
          ~fix:"Name the logo: an SVG, or a PNG of at least 512 px.";
      ]
      "give lfm tools icons the logo"
  else
    match I.probe [ ((), input) ] with
    | Ok [ ((), Error e) ] | Error e ->
        fail
          [
            Rule.report Tool_rules.image
              (Printf.sprintf "%s cannot be read: %s." input e)
              ~fix:"Name an SVG, or a PNG of at least 512 px.";
          ]
          "give lfm tools icons an SVG or a large PNG"
    | Ok [ ((), Ok (i : I.info)) ] when i.format <> Svg && min i.width i.height < 512 ->
        fail
          [
            Rule.report Tool_rules.image
              (Printf.sprintf
                 "%s is %d×%d px; icons are drawn up to 512 px, so a smaller source turns blurry."
                 input i.width i.height)
              ~fix:"Give the SVG of the logo, or a PNG of at least 512×512.";
          ]
          "give lfm tools icons an SVG or a PNG of at least 512 px"
    | Ok [ ((), Ok (i : I.info)) ] -> (
        let svg = i.format = Svg in
        let path f = Filename.concat out f in
        Fs.mkdir_p out;
        let outs = Icons.to_list (Icons.map (fun z -> z) Icons.sizes) in
        let files = Icons.to_list names in
        match
          I.encode ~emit:Lfm_base.Fs.install
            [
              {
                I.src = input;
                fonts = [];
                images = None;
                outs = List.map2 (fun z f -> (f, Icons.out z (path f))) outs files;
              };
            ]
        with
        | Error e ->
            fail
              [
                Rule.report Tool_rules.image ("The encoder failed: " ^ e)
                  ~fix:"Report this to lfm with the logo.";
              ]
              "report it to lfm"
        | Ok [ (_, Error e) ] ->
            fail
              [
                Rule.report Tool_rules.image
                  (Printf.sprintf "%s cannot be drawn: %s." input e)
                  ~fix:"Check that the logo file is not damaged.";
              ]
              "give lfm tools icons a readable logo"
        | Ok [ (_, Ok results) ] -> (
            let bad =
              List.filter_map
                (fun (f, r) ->
                  match r with
                  | Ok () -> None
                  | Error (I.Bad_image e | I.Not_written e) ->
                      Some
                        (Rule.report Tool_rules.image
                           (Printf.sprintf "%s was not made: %s." f e)
                           ~fix:"Check that -o is a folder that can be written to."))
                results
            in
            (* The SVG itself serves browsers that take it, sharp at every size. *)
            let svg_copy =
              if svg then
                match Fs.read input with
                | Some b -> (
                    try
                      Fs.write_atomic (path "icon.svg") b;
                      [ "icon.svg" ]
                    with Sys_error _ -> [])
                | None -> []
              else []
            in
            let site =
              match name with
              | Some n -> n
              | None -> Filename.remove_extension (Filename.basename input)
            in
            let manifest =
              Icons.manifest ~name:site
                ~icons:
                  [
                    ("/" ^ names.png192, 192, false);
                    ("/" ^ names.png512, 512, false);
                    ("/" ^ names.maskable, 512, true);
                  ]
            in
            match Fs.write_atomic (path "manifest.webmanifest") (manifest ^ "\n") with
            | exception Sys_error e ->
                fail
                  [
                    Rule.report Tool_rules.output
                      (Printf.sprintf "%s cannot be written: %s." (path "manifest.webmanifest") e)
                      ~fix:"Check that -o is a folder that can be written to.";
                  ]
                  "fix -o and run it again"
            | () ->
                let tags =
                  String.concat ""
                    (List.map
                       (fun n -> Lfm_html.Html.to_string [ n ] ^ "\n")
                       (Icons.links
                          ~has:(fun _ -> false)
                          ~authored_svg:false ~ico:("/" ^ names.ico)
                          ~svg:(if svg then Some "/icon.svg" else None)
                          ~apple:("/" ^ names.apple) ~manifest:"/manifest.webmanifest"))
                in
                let made = files @ svg_copy @ [ "manifest.webmanifest" ] in
                let body =
                  [
                    Printf.sprintf "%s → %s" (Filename.basename input) (String.concat ", " made);
                    Printf.sprintf
                      "put them at the site's root (crawlers ask for /favicon.ico); the manifest \
                       names the site %s%s"
                      (Text.quote site)
                      (if name = None then " (--name sets it)" else "");
                  ]
                  @
                  if (not svg) && i.width <> i.height then
                    [
                      Printf.sprintf
                        "the logo is %d×%d, not square: each icon fits it in and centres it" i.width
                        i.height;
                    ]
                  else []
                in
                Tool.make ~pipes:true ~body ~payload:(Tool.Text tags)
                  (Report.make "tools icons"
                     ~headline:
                       (Printf.sprintf "made %d icon files in %.0f ms" (List.length made)
                          ((Unix.gettimeofday () -. t0) *. 1000.))
                     ~findings:bad
                     ~data:
                       [
                         ("files", `List (List.map (fun f -> `String (path f)) made));
                         ("tags", `String tags);
                       ]
                     ~next:
                       (if bad = [] then "paste the tags into every page's <head>"
                        else "fix what the findings name and run it again")))
        | Ok _ -> fail [] "report it to lfm")
    | Ok _ -> fail [] "report it to lfm"

(* ── Tests ── *)

let%test
    "every icon file, the manifest and the head tags from an SVG; a small raster refused [budget \
     400ms: real encodes]" =
  Lfm_testkit.with_temp_dir "lfm-tools-icons" (fun dir ->
      let logo = Filename.concat dir "logo.svg" in
      Out_channel.with_open_bin logo (fun oc ->
          output_string oc
            "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 64 64'><circle cx='32' cy='32' \
             r='30' fill='#c00'/></svg>");
      let out = Filename.concat dir "public" in
      let t = run ~name:"Acme" ~out logo in
      let small = Filename.concat dir "small.png" in
      (match
         I.encode ~emit:Lfm_base.Fs.install
           [
             {
               I.src = logo;
               fonts = [];
               images = None;
               outs = [ ((), I.out ~kind:Png ~width:64 small) ];
             };
           ]
       with
      | Ok [ (_, Ok _) ] -> ()
      | _ -> failwith "fixture");
      let refused = run ~out:(Filename.concat dir "x") small in
      List.for_all
        (fun f -> Sys.file_exists (Filename.concat out f))
        [
          "favicon.ico";
          "apple-touch-icon.png";
          "icon-192.png";
          "icon-512.png";
          "icon-maskable-512.png";
          "icon.svg";
          "manifest.webmanifest";
        ]
      && (match t.payload with
        | Tool.Text tags ->
            Text.contains tags "<link rel=\"icon\" href=\"/icon.svg\" type=\"image/svg+xml\">"
            && Text.contains tags "apple-touch-icon"
        | _ -> false)
      && Text.contains
           (Option.get (Fs.read (Filename.concat out "manifest.webmanifest")))
           "\"name\":\"Acme\""
      &&
      match refused.report.findings with
      | [ d ] -> Rule_id.to_string d.rule = "tools.image" && Text.contains d.message "64×64"
      | _ -> false)
