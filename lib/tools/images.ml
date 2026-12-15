(* lfm tools images (rewrite/tools.md): responsive WebP variants of photos, made as lfm compile makes
   them (orientation applied, sRGB, metadata stripped, never wider than the source), and the <img>
   tag that serves them, on stdout. *)
open Lfm_base
module I = Lfm_native.Image
module Plan = Lfm_compile.Media_plan

let raster f =
  List.mem
    (String.lowercase_ascii (Filename.extension f))
    [ ".jpg"; ".jpeg"; ".png"; ".webp"; ".gif"; ".svg" ]

(* Every image an input names: a file, or the images under a folder (hidden ones left out), each
   with the path its variants keep under -o. *)
let sources inputs =
  List.fold_left
    (fun (ok, bad) input ->
      if not (Sys.file_exists input) then
        ( ok,
          bad
          @ [
              Rule.report Tool_rules.input (input ^ " does not exist.")
                ~fix:"Name JPEG, PNG, WebP or GIF files, or folders of them.";
            ] )
      else if Sys.is_directory input then
        let hidden rel =
          List.exists (fun s -> String.length s > 0 && s.[0] = '.') (String.split_on_char '/' rel)
        in
        let found =
          List.filter (fun r -> raster r && not (hidden r)) (Fs.files_under input)
          |> List.map (fun r -> (Filename.concat input r, Filename.dirname r))
        in
        if found = [] then
          ( ok,
            bad
            @ [
                Rule.report Tool_rules.input (input ^ " holds no image.")
                  ~fix:"Name a folder with JPEG, PNG, WebP or GIF files.";
              ] )
        else (ok @ found, bad)
      else if raster input then (ok @ [ (input, ".") ], bad)
      else
        ( ok,
          bad
          @ [
              Rule.report Tool_rules.input
                (input ^ " is not an image lfm reads.")
                ~fix:"Name JPEG, PNG, WebP or GIF files, or folders of them.";
            ] ))
    ([], []) inputs

let run ?width ?sizes ~out inputs =
  let t0 = Unix.gettimeofday () in
  let found, bad = sources inputs in
  let probed =
    match I.probe (List.map (fun (path, sub) -> ((path, sub), path)) found) with
    | Ok l -> l
    | Error e -> List.map (fun (k, _) -> (k, Error e)) (List.map (fun (p, s) -> ((p, s), p)) found)
  in
  (* What each source becomes: its variants (width, descriptor, file) and the src among them. *)
  let plans, notes, unread =
    List.fold_left
      (fun (plans, notes, unread) (((path, sub), r) : (string * string) * (I.info, string) result)
         ->
        let name = Filename.basename path in
        match r with
        | Error e ->
            ( plans,
              notes,
              unread
              @ [
                  Rule.report Tool_rules.image
                    (Printf.sprintf "%s cannot be read: %s." path e)
                    ~fix:"Check that it is an image file, not damaged or empty.";
                ] )
        | Ok (i : I.info) when i.format = Svg ->
            ( plans,
              notes @ [ name ^ " is a vector image: it ships as it is, sharp at every size" ],
              unread )
        | Ok i when i.animated ->
            ( plans,
              notes
              @ [ name ^ " is animated: left as it is, since a still WebP would drop its motion" ],
              unread )
        | Ok i ->
            let stem = Filename.remove_extension name in
            let file w =
              Filename.concat (Filename.concat out sub) (Printf.sprintf "%s-%d.webp" stem w)
            in
            let candidates, src =
              match width with
              | Some w -> (
                  match Plan.fixed_widths ~width:w ~source:i.width with
                  | (one, _) :: _ as l -> (l, one)
                  | [] -> ([ (min w i.width, "1x") ], min w i.width))
              | None -> Plan.fluid_widths ~source:i.width
            in
            ( (path, sub, i, List.map (fun (w, d) -> (w, d, file w)) candidates, src) :: plans,
              notes,
              unread ))
      ([], [], []) probed
  in
  let plans = List.rev plans in
  let jobs =
    List.map
      (fun (path, _, _, cands, _) ->
        {
          I.src = path;
          fonts = [];
          images = None;
          outs = List.map (fun (w, _, f) -> (f, I.out ~kind:Webp ~width:w f)) cands;
        })
      plans
  in
  List.iter
    (fun (_, _, _, cands, _) -> List.iter (fun (_, _, f) -> Fs.mkdir_p (Filename.dirname f)) cands)
    plans;
  let encoded = match jobs with [] -> Ok [] | _ -> I.encode ~emit:Lfm_base.Fs.install jobs in
  let failures, written =
    match encoded with
    | Error e ->
        ( [
            Rule.report Tool_rules.image ("The encoder failed: " ^ e)
              ~fix:"Report this to lfm with the images.";
          ],
          [] )
    | Ok results ->
        List.fold_left
          (fun (fs, ws) ((job : string I.job), r) ->
            match r with
            | Error e ->
                ( fs
                  @ [
                      Rule.report Tool_rules.image
                        (Printf.sprintf "%s cannot be encoded: %s." job.src e)
                        ~fix:"Check that the image is not damaged.";
                    ],
                  ws )
            | Ok outs ->
                List.fold_left
                  (fun (fs, ws) (f, o) ->
                    match o with
                    | Ok () -> (fs, ws @ [ f ])
                    | Error (I.Bad_image e | I.Not_written e) ->
                        ( fs
                          @ [
                              Rule.report Tool_rules.image
                                (Printf.sprintf "%s was not made: %s." f e)
                                ~fix:"Check that -o is a folder that can be written to.";
                            ],
                          ws ))
                  (fs, ws) outs)
          ([], []) results
  in
  (* The tag per source: paths relative to -o, where the page links the variants from. *)
  let rel f = Fs.relative ~base:(Fs.absolute out) (Fs.absolute f) in
  let tags =
    List.map
      (fun (_, _, (i : I.info), cands, src) ->
        let src_file =
          match List.find_opt (fun (w, _, _) -> w = src) cands with
          | Some (_, _, f) -> f
          | None -> ""
        in
        let w, h =
          match width with
          | Some w ->
              (w, max 1 (int_of_float (Float.round (float w *. float i.height /. float i.width))))
          | None -> (i.width, i.height)
        in
        Printf.sprintf "<img src=%s%s%s width=%d height=%d alt=\"\">"
          (Lfm_html.Html.quoted (rel src_file))
          (match cands with
          | [ _ ] -> ""
          | _ ->
              " srcset="
              ^ Lfm_html.Html.quoted
                  (String.concat ", " (List.map (fun (_, d, f) -> rel f ^ " " ^ d) cands)))
          (match width with
          | Some _ -> ""
          | None -> " sizes=" ^ Lfm_html.Html.quoted (Option.value ~default:"100vw" sizes))
          w h)
      plans
  in
  let body =
    List.map
      (fun (path, _, (i : I.info), cands, _) ->
        Printf.sprintf "%s  %d×%d → %s" (Filename.basename path) i.width i.height
          (String.concat ", " (List.map (fun (w, _, _) -> string_of_int w) cands)))
      plans
    @ (if width = None && sizes = None && plans <> [] then
         [
           "no --sizes or --width: browsers assume each image fills the screen; say how wide it \
            shows for smaller downloads";
         ]
       else [])
    @ notes
    @
    if plans <> [] then
      [ Printf.sprintf "the tags' paths are relative to %s; fill in each alt" (Human.relative out) ]
    else []
  in
  let findings = bad @ unread @ failures in
  let headline =
    if plans = [] then "made nothing"
    else
      Printf.sprintf "made %d variants of %d image%s in %.0f ms" (List.length written)
        (List.length plans)
        (if List.length plans = 1 then "" else "s")
        ((Unix.gettimeofday () -. t0) *. 1000.)
  in
  let next =
    if plans = [] then "give lfm tools images JPEG, PNG, WebP or GIF files"
    else if findings <> [] then "fix what the findings name and run it again"
    else "paste the tags into the page and write each alt"
  in
  Tool.make ~pipes:true ~body
    ~payload:(if tags = [] then Tool.Nothing else Tool.Text (String.concat "\n" tags ^ "\n"))
    (Report.make "tools images" ~headline ~findings
       ~data:
         [
           ( "images",
             `List
               (List.map2
                  (fun (path, _, (i : I.info), cands, src) tag ->
                    `Assoc
                      [
                        ("source", `String path);
                        ("pixels", `List [ `Int i.width; `Int i.height ]);
                        ( "variants",
                          `List
                            (List.map
                               (fun (w, d, f) ->
                                 `Assoc
                                   [
                                     ("width", `Int w);
                                     ("descriptor", `String d);
                                     ("path", `String f);
                                   ])
                               cands) );
                        ("src", `Int src);
                        ("tag", `String tag);
                      ])
                  plans tags) );
           ("written", `List (List.map (fun f -> `String f) written));
         ]
       ~next)

(* ── Tests: sources made by the encoder itself ── *)

let%test
    "variants as compile makes them, the tag on stdout; fixed widths 1x and 2x; SVG left as it is \
     [budget 800ms: real encodes]" =
  Lfm_testkit.with_temp_dir "lfm-tools-images" (fun dir ->
      let p f = Filename.concat dir f in
      let svg = p "src.svg" in
      Out_channel.with_open_bin svg (fun oc ->
          output_string oc
            "<svg xmlns='http://www.w3.org/2000/svg' width='1000' height='500'><rect width='1000' \
             height='500' fill='#2a6'/></svg>");
      (match
         I.encode ~emit:Lfm_base.Fs.install
           [
             {
               I.src = svg;
               fonts = [];
               images = None;
               outs = [ ((), I.out ~kind:Png ~width:1000 (p "hero.png")) ];
             };
           ]
       with
      | Ok [ (_, Ok _) ] -> ()
      | _ -> failwith "fixture");
      let fluid = run ~sizes:"50vw" ~out:(p "out") [ p "hero.png"; svg ] in
      let fixed = run ~width:300 ~out:(p "fixed") [ p "hero.png" ] in
      let text (t : Tool.t) = match t.payload with Tool.Text s -> s | _ -> "" in
      text fluid
      (* 960 is within 10 % of the source's 1000 px: not worth an encode. *)
      = "<img src=\"hero-1000.webp\" srcset=\"hero-480.webp 480w, hero-640.webp 640w, \
         hero-768.webp 768w, hero-1000.webp 1000w\" sizes=\"50vw\" width=1000 height=500 alt=\"\">\n"
      && List.for_all
           (fun w -> Sys.file_exists (p (Printf.sprintf "out/hero-%d.webp" w)))
           [ 480; 640; 768; 1000 ]
      && List.exists (fun l -> Text.contains l "src.svg is a vector image") fluid.body
      && text fixed
         = "<img src=\"hero-300.webp\" srcset=\"hero-300.webp 1x, hero-600.webp 2x\" width=300 \
            height=150 alt=\"\">\n")
