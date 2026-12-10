(* /_dev/frames/: every page painted whole and as a visitor scrolls it, at phone, tablet and
   desktop width, for review by eye (6.5, tiers 2 and 3: a page with scripts as they leave each position). Frames are painted when a page's view is asked for and kept in
   memory by what they show (the page's bytes and the files it loads), so a compile that left a
   page alone paints nothing again. Nothing is written to disk. *)
open Lfm_base
module Foreign = Lfm_compile.Foreign
module Paint = Lfm_native.Paint

let widths = Lfm_native.Style.viewports

(* Painted frames by page path and width: what they were painted from, and the frames. *)
let cache : (string * int, Digest.t * Paint.frames) Hashtbl.t = Hashtbl.create 16
let lock = Mutex.create ()
let esc = Lfm_html.Html.escape_text

(* The page served at [path] in the output, with the files the engine paints it from. *)
let page ~output path =
  match Foreign.folder output with
  | Error _ -> None
  | Ok site -> (
      match
        List.find_opt
          (fun (p : Foreign.page) ->
            match Href.parse p.served with Ok u -> u.path = path | Error _ -> false)
          site.pages
      with
      | None -> None
      | Some p -> (
          match
            Lfm_native.Html5.parse
              [ ((), { Lfm_native.Html5.bytes = p.bytes; charset = Some "utf-8" }) ]
          with
          | Ok [ ((), Ok doc) ] ->
              Some (p, Foreign.previews ~shipped:site.shipped site.styles [ (p, doc) ], site.paths)
          | _ -> Some (p, site.styles, site.paths)))

(* Every width's frames of the page, painted now where what they show changed. *)
let frames ~output path =
  match page ~output path with
  | None -> Error (path ^ " is not a page of the site's output.")
  | Some (p, files, paths) ->
      let key =
        Digest.string
          (String.concat "\000"
             (p.bytes
              :: List.concat_map
                   (fun (f : Lfm_native.Style.file) -> [ f.url; Digest.string f.data ])
                   files
             @ paths))
      in
      let stale =
        Mutex.protect lock (fun () ->
            List.filter
              (fun (w, _) ->
                match Hashtbl.find_opt cache (path, w) with Some (k, _) -> k <> key | None -> true)
              widths)
      in
      (match
         Paint.frames
           ~options:{ Paint.default with full = true; format = `Jpeg }
           ~paths ~files
           (List.map
              (fun (width, height) ->
                (width, { Paint.html = p.bytes; base = p.served; width; height }))
              stale)
       with
      | Ok painted ->
          Mutex.protect lock (fun () ->
              List.iter
                (fun (w, r) ->
                  match r with Ok f -> Hashtbl.replace cache (path, w) (key, f) | Error _ -> ())
                painted)
      | Error _ -> ());
      Ok
        (Mutex.protect lock (fun () ->
             List.filter_map
               (fun (w, h) ->
                 Option.map (fun (_, f) -> ((w, h), f)) (Hashtbl.find_opt cache (path, w)))
               widths))

(* One frame's JPEG, from what the page's view painted. *)
let shot ~path ~width k =
  Mutex.protect lock (fun () ->
      Option.bind
        (Hashtbl.find_opt cache (path, width))
        (fun (_, (f : Paint.frames)) -> Option.map snd (List.nth_opt f.shots k)))

(* The whole page's image at a width, from what the page's view painted. *)
let full ~path ~width =
  Mutex.protect lock (fun () ->
      Option.bind
        (Hashtbl.find_opt cache (path, width))
        (fun (_, (f : Paint.frames)) -> Option.map (fun (x : Paint.full) -> x.image) f.full))

let style =
  ":root{color-scheme:light;background:#fff}body{font:15px/1.5 \
   system-ui,sans-serif;margin:24px;color:#18181b}a{color:#1d4ed8}nav{display:flex;flex-wrap:wrap;gap:4px \
   14px;margin:8px 0}details{margin:0 0 16px}nav \
   a[aria-current]{color:#18181b;font-weight:600;text-decoration:none}.cols{display:flex;gap:24px;align-items:flex-start;overflow-x:auto}.col{flex:none}.col \
   img{display:block;border:1px solid #d4d4d8;margin:0 0 8px}.col h2{font-size:14px;margin:0 0 \
   8px}"

(* Where a page's frames are served: /_dev/frames/ followed by the page's path. *)
let href path = "/_dev/frames" ^ Http.encode path

let view ~output ~pages path =
  let nav =
    String.concat ""
      (List.map
         (fun p ->
           Printf.sprintf {|<a href="%s"%s>%s</a>|}
             (esc (href p))
             (if p = path then " aria-current=page" else "")
             (esc p))
         pages)
  in
  (* A path that is no page opens the list, so the next click finds one. *)
  let page ?(open_ = false) body =
    Printf.sprintf
      {|<!doctype html><html lang=en><meta charset=utf-8><title>lfm dev · frames · %s</title><style>%s</style><h1>Frames of %s</h1><p>The whole page, then the page as a visitor scrolls it, half a screen at a time, at phone, tablet and desktop width. <a href="%s">The page</a> · <a href="/_dev/">Findings</a></p><details%s><summary>All pages (%d)</summary><nav aria-label=Pages>%s</nav></details>%s|}
      (esc path) style (esc path)
      (esc (Http.encode path))
      (if open_ then " open" else "")
      (List.length pages) nav body
  in
  match frames ~output path with
  | Error e ->
      Error (page ~open_:true (Printf.sprintf "<p>%s Pick one of the pages above.</p>" (esc e)))
  | Ok all ->
      let col ((w, h), (f : Paint.frames)) =
        (* Shown at half size: a desktop frame stays readable beside the phone's. *)
        Printf.sprintf {|<div class=col><h2>%d×%d · %d frames</h2>%s%s</div>|} w h
          (List.length f.shots)
          (match f.full with
          | Some x ->
              Printf.sprintf
                {|<a href="%s?w=%d&amp;full=1"><img src="%s?w=%d&amp;full=1" width=%d height=%d alt="%s at %d×%d, the whole page" loading=lazy></a>|}
                (esc (href path))
                w
                (esc (href path))
                w (w / 2) (x.height / 2) (esc path) w h
          | None -> "")
          (String.concat ""
             (List.mapi
                (fun k (scroll, _) ->
                  Printf.sprintf
                    {|<img src="%s?w=%d&amp;k=%d" width=%d height=%d alt="%s at %d×%d from %.0f px" loading=lazy>|}
                    (esc (href path))
                    w k (w / 2) (h / 2) (esc path) w h scroll)
                f.shots))
      in
      Ok (page (Printf.sprintf "<div class=cols>%s</div>" (String.concat "" (List.map col all))))

(* ── Tests ── *)

let%test
    "frames: every width painted from the output, every page a link away, kept until the page \
     changes [budget 400ms: three widths painted twice]" =
  Lfm_testkit.with_temp_dir "lfm-frames" @@ fun d ->
  let home body =
    Fs.write_atomic (Filename.concat d "index.html")
      ({|<!doctype html><html lang=en><head><link rel=stylesheet href=/s.css></head><body>|} ^ body)
  in
  Fs.write_atomic (Filename.concat d "s.css") "body{margin:0}.tall{height:2400px;background:#123}";
  home {|<div class=tall></div>|};
  let jpeg = function
    | Some b -> String.length b > 2 && String.sub b 0 2 = "\xff\xd8"
    | None -> false
  in
  match (view ~output:d ~pages:[ "/"; "/a b/" ] "/", view ~output:d ~pages:[ "/" ] "/nope/") with
  | Ok html, Error missing ->
      let cached () = Hashtbl.find cache ("/", fst (List.hd widths)) in
      let first = cached () in
      let again = frames ~output:d "/" in
      let kept = cached () == first in
      home {|<div class=tall></div><p>More</p>|};
      ignore (frames ~output:d "/");
      List.for_all
        (fun (w, _) ->
          Text.contains html (Printf.sprintf {|src="/_dev/frames/?w=%d&amp;k=0"|} w)
          && Text.contains html (Printf.sprintf {|src="/_dev/frames/?w=%d&amp;full=1"|} w))
        widths
      && jpeg (full ~path:"/" ~width:(fst (List.hd widths)))
      && Text.contains html {|<a href="/_dev/frames/a%20b/">|}
      && Text.contains missing "is not a page"
      && Text.contains missing "<details open>"
      && (not (Text.contains html "<details open>"))
      && jpeg (shot ~path:"/" ~width:(fst (List.hd widths)) 0)
      && shot ~path:"/" ~width:(fst (List.hd widths)) 99 = None
      && Result.is_ok again && kept
      && cached () != first
  | _ -> false
