(* Files the pages reference (5.4, 6.2), in five stages over one shared state (Media_state):
   1. resolve (Media_resolve): each page's references collected in parallel, then each resolved once
      from the file it is written in, against the site's boundary;
   2. probe every image (one native call, unchanged files from the index);
   3. plan what ships: responsive WebP variants, share images, icon sets, copies (Media_plan);
   4. encode what the cache lacks (one native call, Media_plan);
   5. place every reference inline or as a content-hashed file under /_assets/, rewriting the pages
      in parallel (Media_place). *)
open Lfm_base
module H = Lfm_html.Html
module S = Media_state

type page = S.page = {
  path : string;
  dir : string;
  html : H.node list;
  config_dirs : string -> string list;
}

type stats = { cache : string; used : string list; encoded : int; seconds : float; read : int }

type result = {
  pages : (string * H.node list) list;
  css : (string * string) list;
  files : Output.t list;
  shipped : (string * Lfm_check.Page.shipped) list;
  made : (string * Lfm_native.Provenance.t) list;
  previews : (string * string) list;
  findings : Diagnostic.t list;
  stats : stats;
}

let plans = Stage.create ()

(* All references to an image decide together how it ships (sharing, sizes, the smallest
   preview). Keep this plan across text edits. The trees themselves are placed separately. *)
let run ?(par = Lfm_par.sequential) ?now ?(model = Lfm_tmpl.Value.Map []) ?(note = ignore)
    ~(mode : Bundling.mode) ~root ~outdir ~site ~comp_dir ~render_svg (pages : page list) css_urls =
  let refs =
    Prof.stage "    collect" (fun () ->
        Media_resolve.collect ~par ~comp_dir ~root ~outdir ~model pages)
  in
  let fresh = ref false in
  let st, res, plan, fields, used =
    Stage.get plans root (model, site, outdir, refs, css_urls) @@ fun () ->
    fresh := true;
    let fields = ref [] in
    let render_svg = render_svg ~note:(fun field -> fields := field :: !fields) in
    let st = S.create ~root ~outdir in
    let res =
      Prof.stage "    resolve" (fun () ->
          Media_resolve.run st ~site ~comp_dir ~render_svg pages refs css_urls)
    in
    Prof.stage "    probe" (fun () -> S.probe st);
    let plan = Prof.stage "    plan" (fun () -> Media_plan.run st res pages) in
    let used = Media_plan.used plan @ S.written st in
    List.iter (fun file -> ignore (Fs.stamp (Filename.concat (S.cache st) file))) used;
    (st, res, plan, List.rev !fields, used)
  in
  List.iter note fields;
  let placed =
    Prof.stage "    place" (fun () -> Media_place.run ~par st res plan ~mode ~site pages)
  in
  if !fresh then Prof.stage "    index" (fun () -> S.save_index ?now st);
  {
    pages = placed.pages;
    css = placed.css;
    files = placed.files;
    shipped = placed.shipped;
    made = placed.made;
    previews = placed.previews;
    findings = S.findings st @ placed.findings;
    stats =
      {
        cache = S.cache st;
        used;
        encoded = (if !fresh then Media_plan.encoded plan else 0);
        seconds = (if !fresh then Media_plan.seconds plan else 0.);
        read = (if !fresh then S.read st else 0);
      };
  }

(* Delete cache entries a full build did not use: the cache never outgrows the site (6.3). *)
let sweep ~cache ~used =
  let keep = Hashtbl.create 64 in
  List.iter (fun n -> Hashtbl.replace keep n ()) used;
  match Sys.readdir cache with
  | names ->
      Array.iter
        (fun n ->
          if not (Hashtbl.mem keep n) then
            try Sys.remove (Filename.concat cache n) with Sys_error _ -> ())
        names
  | exception Sys_error _ -> ()

(* ── Tests over a real folder: sources are made by the encoder itself, so no binary fixtures. ── *)

let%test "references resolve, plan, encode, cache and place by mode [budget 600ms: real encodes]" =
  Lfm_testkit.with_temp_dir "lfm-media" @@ fun root ->
  let p rel = Filename.concat root rel in
  List.iter Fs.mkdir_p [ p "page"; p "_shared/card"; p "_shared/brand" ];
  let svg file w h =
    let s = p (file ^ ".svg") in
    Fs.write_atomic s
      (Printf.sprintf
         "<svg xmlns='http://www.w3.org/2000/svg' width='%d' height='%d'><rect width='%d' \
          height='%d' fill='#2a6'/></svg>"
         w h w h);
    match
      Lfm_native.Image.encode ~emit:Lfm_base.Fs.install
        [
          {
            Lfm_native.Image.src = s;
            fonts = [];
            images = None;
            outs = [ ((), Lfm_native.Image.out ~kind:Png ~width:w (p file)) ];
          };
        ]
    with
    | Ok [ (_, Ok _) ] -> ()
    | _ -> failwith "fixture"
  in
  svg "page/hero.png" 1000 500;
  svg "page/tiny.png" 40 40;
  svg "page/near.png" 301 200;
  svg "_shared/card/c.png" 300 300;
  svg "_shared/brand/logo.png" 64 64;
  let el name attrs = H.el ~attrs name [] in
  let img ?(more = []) src = el "img" ([ ("src", Some src); ("alt", Some "") ] @ more) in
  let html =
    [
      img "hero.png" ~more:[ ("width", Some "300") ];
      img "hero.png" ~more:[ ("sizes", Some "50vw") ];
      img "tiny.png" ~more:[ ("width", Some "20") ];
      img "near.png" ~more:[ ("width", Some "300") ];
      img "tiny.png";
      img "nope.png";
      img "../../outside.png";
      img "_shared/brand/logo.png" ~more:[ ("width", Some "32") ];
      H.origin "card" [ img "c.png" ~more:[ ("width", Some "100") ] ];
    ]
  in
  let page =
    {
      path = "/";
      dir = p "page";
      html;
      config_dirs = (fun s -> if s = "_shared/brand/logo.png" then [ root ] else []);
    }
  in
  let css_url : Lfm_native.Css.url =
    { placeholder = "PH1"; url = "tiny.png"; file = p "page/page.css"; line = 1; column = 1 }
  and css_missing : Lfm_native.Css.url =
    { placeholder = "PH2"; url = "gone.png"; file = p "page/page.css"; line = 3; column = 5 }
  in
  (* Saved as a compile a few seconds later would save: every file settled (Fs.settled). *)
  let go mode =
    run
      ~now:(Unix.gettimeofday () +. 60.)
      ~mode ~root ~outdir:(p "_output")
      ~site:(Lfm_site.Url.base "https://x.test")
      ~comp_dir:(fun n -> p ("_shared/" ^ n))
      ~render_svg:(fun ~note:_ ~owner:_ ~file:_ -> Error [])
      [ page ] [ css_url; css_missing ]
  in
  let r = go Dynamic in
  (* Everything the first run read or wrote, its generated icon in .lfm/ included, made older than
     the index's racy window: as a compile a few seconds later sees it. *)
  let past = Unix.time () -. 60. in
  let rec age d =
    Array.iter
      (fun n ->
        let f = Filename.concat d n in
        if Sys.is_directory f then age f else Unix.utimes f past past)
      (Sys.readdir d)
  in
  age root;
  let efficient = go Efficient in
  let again = go Dynamic in
  let out = H.to_string (snd (List.hd efficient.pages)) in
  let rules = List.map (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule) r.findings in
  let data_urls (rr : result) =
    List.length
      (String.split_on_char ',' (H.to_string (snd (List.hd rr.pages)))
      |> List.filter (String.ends_with ~suffix:"webp;base64"))
  in
  List.sort compare rules = [ "assets.missing"; "assets.missing"; "assets.outside"; "images.sizes" ]
  (* a stylesheet's url() is reported where it is written *)
  && List.exists
       (fun (d : Diagnostic.t) ->
         match d.location with
         | Some { at = Some at; file; _ } ->
             Filename.basename file = "page.css" && at.line = 3 && at.column = 5
         | _ -> false)
       r.findings
  (* fixed width: 1x and 2x, unless the source is barely wider; fluid: the steps at least 10 %
     narrower than the source's 1000 px (960 is not), then 1000 *)
  && Text.contains out "/_assets/hero-300-"
  && Text.contains out "-600-" && Text.contains out " 2x" && Text.contains out "near-300-"
  && (not (Text.contains out "near-301-"))
  && List.for_all (Text.contains out) [ "hero-480-"; "hero-640-"; "hero-768-"; "hero-1000-" ]
  && (not (Text.contains out "hero-960-"))
  && (not (Text.contains out "hero-1200-"))
  (* the component's image resolved from its folder; small single-page images inline in dynamic *)
  && Text.contains out "c-100-"
  && data_urls r > 0
  && List.assoc_opt "PH1" r.css <> None
  && r.stats.encoded > 0 && again.stats.encoded = 0
  (* an unchanged site is answered by the index: nothing probed or hashed again *)
  && r.stats.read > 0
  && again.stats.read = 0
  && data_urls efficient = 0
