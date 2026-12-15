(* One queue per site. A second edit replaces a queued painting and takes
   precedence over work left over from an earlier build. *)
open Lfm_base
module Paint = Lfm_native.Paint
module B = Lfm_compile.Build

let screens = List.combine [ "phone"; "tablet"; "desktop" ] Lfm_native.Style.viewports
let folder path = Filename.concat ".lfm/frames" (B.frame_dir path)
let png path name = Filename.concat (folder path) (name ^ ".png")

type t = {
  mutable pages : B.frame list;
  mutable pending : B.frame list;
  mutable files : Lfm_native.Style.file list;
  mutable resources : string -> Lfm_native.Style.file list;
  mutable paths : string list;
  mutable painting : string option;
  ready : Eio.Condition.t;
}

let paint ~files ~paths (f : B.frame) =
  let options = { Paint.default with frames = false; full = true; format = `Png } in
  let docs =
    List.map
      (fun (name, (width, height)) -> (name, { Paint.html = f.html; base = f.url; width; height }))
      screens
  in
  match Paint.frames ~options ~paths ~files docs with
  | Error _ -> []
  | Ok frames ->
      List.filter_map
        (function name, Ok { Paint.full = Some full; _ } -> Some (name, full.image) | _ -> None)
        frames

let safe path =
  List.for_all
    (fun part -> part <> "" && part <> "." && part <> "..")
    (String.split_on_char '/' (B.frame_dir path))
  && List.for_all
       (fun dir ->
         match Unix.lstat dir with
         | { st_kind = S_DIR; _ } -> true
         | _ -> false
         | exception Unix.Unix_error (ENOENT, _, _) -> true)
       (let rec parents p = if p = "." then [] else p :: parents (Filename.dirname p) in
        parents (folder path))

let save path frames =
  if safe path then List.iter (fun (name, data) -> Fs.write_atomic (png path name) data) frames

let contains pages p = List.exists (fun (f : B.frame) -> f.path = p) pages

let submit t served (input : B.preview) changed =
  let current (f : B.frame) = contains input.frames f.path && not (contains changed f.path) in
  List.iter
    (fun (f : B.frame) ->
      if (not (contains input.frames f.path)) && safe f.path then
        List.iter
          (fun (name, _) -> try Unix.unlink (png f.path name) with Unix.Unix_error _ -> ())
          screens)
    t.pages;
  t.pages <- input.frames;
  if t.files != input.files then (
    t.files <- input.files;
    t.resources <- Preview.resources served input.files);
  t.paths <- input.paths;
  t.pending <- changed @ List.filter current t.pending

let resume t = Eio.Condition.broadcast t.ready

let start ~share ~sw ~compiling ~notify =
  Fs.rm_rf ".lfm/frames";
  let t =
    {
      pages = [];
      pending = [];
      files = [];
      resources = (fun _ -> []);
      paths = [];
      painting = None;
      ready = Eio.Condition.create ();
    }
  in
  Eio.Fiber.fork_daemon ~sw (fun () ->
      while true do
        let page =
          Eio.Condition.loop_no_mutex t.ready (fun () ->
              match t.pending with
              | p :: rest when not !compiling ->
                  t.pending <- rest;
                  Some p
              | _ -> None)
        in
        t.painting <- Some page.path;
        Eio.Fiber.yield ();
        let files = t.resources page.path and paths = t.paths in
        let frames =
          Eio_unix.run_in_systhread (fun () ->
              Share.run share ~waiting:false @@ fun () ->
              Lfm_par.background Lfm_par.sequential (fun _ -> paint ~files ~paths page))
        in
        t.painting <- None;
        (if contains t.pages page.path && not (contains t.pending page.path) then
           try
             save page.path frames;
             notify page.path
           with Sys_error _ | Unix.Unix_error _ -> ());
        resume t
      done;
      `Stop_daemon);
  t

let idle t = t.painting = None && t.pending = []

(* Serve the view only when its images can be fetched. This also covers a
   first drawing that finishes before the browser opens its event stream. *)
let request t (page : B.frame) =
  let path = page.path in
  if safe path && not (List.for_all (fun (n, _) -> Sys.file_exists (png path n)) screens) then (
    let queued () = t.painting = Some path || contains t.pending path in
    if not (queued ()) then (
      t.pending <- page :: t.pending;
      resume t);
    Eio.Condition.loop_no_mutex t.ready (fun () -> if queued () then None else Some ()))

let view t path =
  let esc = Lfm_html.Html.escape_text in
  let prefix = "/_dev/frames/" in
  let location p = prefix ^ B.frame_dir p ^ "/" in
  let html body =
    Http.respond
      ~headers:[ ("Content-Type", "text/html; charset=utf-8") ]
      200
      ("<!doctype html><meta charset=utf-8><title>lfm frames</title><style>body{font:16px \
        system-ui;margin:2rem}img{max-width:100%}a{margin-right:1rem}</style><a \
        href='/_dev/'>Site</a>" ^ body ^ Client.script)
  in
  let link p = Printf.sprintf "<a href=\"%s\">%s</a>" (Http.encode (location p)) (esc p) in
  let missing () = Http.text 404 "Frame not available." in
  if path = prefix then
    html
      ("<h1>Frames</h1>"
      ^ String.concat "" (List.map (fun (f : B.frame) -> "<p>" ^ link f.path ^ "</p>") t.pages))
  else
    match
      List.find_opt
        (fun (f : B.frame) ->
          path = location f.path || Filename.dirname path ^ "/" = location f.path)
        t.pages
    with
    | None -> missing ()
    | Some f when path = location f.path ->
        request t f;
        html
          ("<a href='/_dev/frames/'>Frames</a><h1>" ^ esc f.path ^ "</h1>"
          ^ String.concat ""
              (List.map
                 (fun (name, _) ->
                   Printf.sprintf "<h2>%s</h2><img src=\"%s.png\" alt=\"%s\">" name name name)
                 screens))
    | Some f -> (
        let name = Filename.basename path in
        if not (safe f.path && List.exists (fun (n, _) -> n ^ ".png" = name) screens) then
          missing ()
        else
          match Fs.read (Filename.concat (folder f.path) name) with
          | Some data -> Http.respond ~headers:[ ("Content-Type", "image/png") ] 200 data
          | None -> missing ())

let%test "newest HTML, all three full-page PNGs [budget 400ms: three native rasters]" =
  let f =
    {
      B.path = "/a";
      url = "https://test.invalid/a/";
      html = "<body style='background:red'>new";
      output = "a/index.html";
      reads = [];
    }
  in
  let frames = paint ~files:[] ~paths:[] f in
  List.length frames = 3
  && List.for_all
       (fun (k, s) -> List.mem_assoc k screens && String.starts_with ~prefix:"\x89PNG" s)
       frames

let%test
    "a broken save keeps served HTML while all three frame files change atomically [budget 600ms: \
     six native rasters and concurrent disk reads]" =
  Lfm_testkit.with_temp_dir "lfm-frame-reader" @@ fun dir ->
  let cwd = Sys.getcwd () in
  Fun.protect ~finally:(fun () -> Unix.chdir cwd) @@ fun () ->
  Unix.chdir dir;
  let served = Preview.create () and path = "/a" in
  let frame color text =
    {
      B.path;
      output = "a/index.html";
      url = "https://c.dev/a/";
      html = Printf.sprintf "<body style='background:%s'>%s</body>" color text;
      reads = [];
    }
  in
  let old = frame "red" "before" and fresh = frame "blue" "broken" in
  let update first broken f =
    Preview.update served ~first ~output:"" ~pages:[ path ] ~broken
      {
        B.frames = [ f ];
        assets = [];
        files = [];
        paths = [];
        downloads = [];
        packages = [];
        previews = [];
      }
  in
  ignore (update true [] old);
  let browser, draw = update false [ path ] fresh in
  let image f = paint ~files:[] ~paths:[] f in
  let before = image old and after = image (List.hd draw) in
  let complete images =
    List.for_all (fun (name, _) -> Fs.read (png path name) = Some (List.assoc name images)) screens
  in
  save path before;
  let initial = complete before in
  let started = Atomic.make false and done_ = Atomic.make false in
  let reader =
    Domain.spawn (fun () ->
        let rec read () =
          List.iter
            (fun (name, _) ->
              let bytes = Fs.read_exn (png path name) in
              if bytes <> List.assoc name before && bytes <> List.assoc name after then
                failwith ("partial " ^ name))
            screens;
          Atomic.set started true;
          if not (Atomic.get done_) then read ()
        in
        Fun.protect ~finally:(fun () -> Atomic.set started true) read)
  in
  Fun.protect
    ~finally:(fun () ->
      Atomic.set done_ true;
      Domain.join reader)
    (fun () ->
      while not (Atomic.get started) do
        Domain.cpu_relax ()
      done;
      for _ = 1 to 5 do
        save path after;
        save path before
      done;
      save path after);
  let html = (Preview.answer served "/a/").body in
  initial && draw = [ fresh ] && browser.reload = [] && Text.contains html "before"
  && (not (Text.contains html "broken"))
  && complete after
  && List.for_all (fun (name, _) -> List.assoc name before <> List.assoc name after) screens
