(* The perf family, as far as the page itself decides it: its size, what it embeds, image hints,
   the viewport, the DOM's size and depth, eager video. Byte budgets for files (CSS, JS, images,
   fonts) come with the asset facts from assemble. *)
open Lfm_base

let html_limit = 2_000_000
let html_warning = 1_800_000
let large_embed = 32 * 1024

let html_size =
  Rule.define "perf.html-size" "The HTML stays under 2,000,000 bytes, uncompressed."
    ~help:
      "Errors above 2,000,000 bytes of uncompressed HTML; the finding lists the largest embedded \
       data URLs. Googlebot stops reading HTML around 2 MB, and every byte delays the first render \
       on a phone. Ship large media and fonts as files; compression does not change this limit."

let html_heavy =
  Rule.define "perf.html-heavy" ~severity:Severity.Warning
    "The HTML stays clear of the 2 MB limit (a warning from 1,800,000 bytes)."
    ~help:
      "Warns from 1,800,000 bytes of uncompressed HTML, before perf.html-size refuses the page. \
       Ship large media and fonts as files."

let inline_assets =
  Rule.define "perf.inline-assets" ~severity:Severity.Warning
    "No embedded data URL takes more than 32 KiB, and no srcset embeds its candidates."
    ~help:
      "Warns when one embedded resource takes more than 32 KiB of the HTML across its occurrences, \
       or when srcset candidates are data URLs. Embedded bytes cannot be cached on their own, and \
       every srcset candidate downloads although the browser shows one. Let lfm pack assets \
       automatically, or ship the source as a file."

let images =
  Rule.define "perf.images" ~severity:Severity.Warning
    "Images reserve their space and use consistent loading hints."
    ~help:
      "Warns for img elements without a valid width and height, images both loading=lazy and \
       fetchpriority=high, and lazy images whose bytes are embedded in the HTML. Without \
       dimensions the page jumps as images load, which hurts reading and Core Web Vitals. Set \
       width and height (lfm fills them for a local raster image when author CSS sizes both axes \
       or neither), and drop lazy on the hero image."

let viewport =
  Rule.define "perf.viewport" ~severity:Severity.Warning "One mobile viewport that keeps zoom."
    ~help:
      "Warns for a missing or repeated viewport meta tag and for user-scalable=no or 0. Without it \
       phones render a shrunken desktop page; without zoom, visitors with low vision cannot read \
       it. Use <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">."

let budgets =
  Rule.define "perf.budgets" ~severity:Severity.Warning
    "What a phone downloads, and the DOM, stay within the page's budgets."
    ~help:
      "Warns when what a phone downloads for the page exceeds its budget. The defaults follow the \
       page's intensity: at balanced CSS 20 KiB and JavaScript 50 KiB (inline and files), images \
       3,000 KiB, video 8,000 KiB, and 400 KiB of images and video for the first screen; \
       restrained allows 30 KiB of JavaScript, 1,500 KiB of images, 4,000 KiB of video and 300 KiB \
       for the first screen; immersive 40 KiB of CSS, 150 KiB of JavaScript, 6,000 KiB of images, \
       20,000 KiB of video and 1,000 KiB for the first screen. Or when the page has more than \
       1,500 elements or nests deeper than 32 levels. Images count as the srcset candidate a 390 \
       px phone picks for each image's laid-out width; each file counts once, and files on other \
       origins are not known. Each byte and element costs download, parse and layout time on the \
       phones many visitors use. Remove what the page does without, compress and resize media; a \
       page with a reason to be larger raises its own in budgets (cssKiB, jsKiB, imageKiB, \
       videoKiB, firstScreenKiB, elements, depth) in lfm.json; in a site, only up to \
       lfm-root.json's."

let image_assets =
  Rule.define "perf.image-assets" ~severity:Severity.Warning
    "Image files stay within 512 KiB, 4,096 px on an edge and 12 megapixels."
    ~help:
      "Warns for an image file the page loads (any srcset candidate, poster or CSS background) \
       over 512 KiB, a raster over 4,096 px on an edge or 12 megapixels, and an img source more \
       than twice its width and height attributes on both axes. Oversized images waste mobile data \
       and memory and slow the largest paint. Resize and re-export each source for its largest \
       real display size and pixel density, or add responsive candidates."

let video =
  Rule.define "perf.video" ~severity:Severity.Warning
    "Video below the first section loads on demand; autoplay video plays inline."
    ~help:
      "Warns when video below the first content section has autoplay or preload=auto, and for \
       autoplay without playsinline. Eager downloads delay the first screen, and phones open \
       autoplay video full screen without playsinline. Use a poster, preload=\"none\" and start \
       playback when it scrolls into view; set muted and playsinline."

let attr d i k = Option.value ~default:"" (Dom.attr d i k)
let ci = Text.equal_ci

(* ── Embedded data URLs, as they occur in the bytes ── *)

type embed = { mime : string; bytes : int; count : int; total : int; offset : int }

let base64_byte c =
  (c >= 'a' && c <= 'z')
  || (c >= 'A' && c <= 'Z')
  || (c >= '0' && c <= '9')
  || c = '+' || c = '/' || c = '='

let uri_delimiter c =
  c <= ' ' || c = '"' || c = '\'' || c = '<' || c = '>' || c = '`' || c = ')' || c = '\\' || c = '}'

(* Every data: URL in the page, the same one counted once with its occurrences; largest first. *)
let embeds =
  Ctx.Fact.v "perf.embeds" (fun c ->
      let s = (Ctx.page c).bytes in
      let n = String.length s in
      let seen = Hashtbl.create 8 and order = ref [] in
      (* Jumps between the letters d: most pages have few data URLs, and none of their bytes match. *)
      let rec find from =
        match String.index_from_opt s from 'd' with
        | Some k when k + 5 <= n -> if Text.at s k "data:" then Some k else find (k + 1)
        | _ -> None
      in
      let rec scan from =
        match if from < n then find from else None with
        | None -> ()
        | Some start ->
            let comma = ref (start + 5) in
            while
              !comma < n
              && !comma - start < 256
              && s.[!comma] <> ','
              && not (uri_delimiter s.[!comma])
            do
              incr comma
            done;
            if !comma >= n || s.[!comma] <> ',' then scan (start + 5)
            else begin
              let header = String.sub s (start + 5) (!comma - start - 5) in
              let b64 = String.ends_with ~suffix:";base64" (String.lowercase_ascii header) in
              let e = ref (!comma + 1) in
              while
                !e < n
                && if b64 then base64_byte s.[!e] else not (uri_delimiter s.[!e] || s.[!e] = '#')
              do
                incr e
              done;
              if !e > !comma + 1 then begin
                let url = String.sub s start (!e - start) in
                let len = !e - start in
                match Hashtbl.find_opt seen url with
                | Some (em : embed) ->
                    Hashtbl.replace seen url
                      { em with count = em.count + 1; total = em.total + len }
                | None ->
                    let mime =
                      match String.lowercase_ascii (List.hd (String.split_on_char ';' header)) with
                      | "" -> "text/plain"
                      | m -> m
                    in
                    order := url :: !order;
                    Hashtbl.replace seen url
                      { mime; bytes = len; count = 1; total = len; offset = start }
              end;
              scan (max !e (start + 5))
            end
      in
      scan 0;
      List.map (Hashtbl.find seen) !order
      |> List.stable_sort (fun a b ->
          if a.total <> b.total then compare b.total a.total else compare a.offset b.offset))

(* ── perf.html-size, perf.html-heavy and perf.inline-assets ── *)

let size_check =
  Check.page "perf.html-size"
    ~media:(Check.Screen "downloads, weight and motion are a screen's: a PDF embeds what it prints")
    [ html_size; html_heavy ] (fun c ->
      let n = String.length (Ctx.page c).bytes in
      if n >= html_warning then begin
        let largest =
          List.filteri (fun k _ -> k < 5) (Ctx.Fact.get c embeds)
          |> List.map (fun e -> Printf.sprintf "%s data URL: %d bytes × %d" e.mime e.bytes e.count)
        in
        let fix =
          "Ship large media and fonts as files; compression does not change this limit."
          ^ if largest = [] then "" else " Largest embeds: " ^ String.concat "; " largest ^ "."
        in
        let rule = if n > html_limit then html_size else html_heavy in
        Ctx.report c rule
          (Printf.sprintf "The HTML is %d bytes uncompressed (warning from %d, limit %d)." n
             html_warning html_limit)
          ~fix
      end)

let inline_check =
  Check.elements "perf.inline-assets"
    ~media:(Check.Screen "downloads, weight and motion are a screen's: a PDF embeds what it prints")
    [ inline_assets ] ~tags:[ "img"; "source" ] (fun c ->
      let d = Ctx.dom c in
      let visit i =
        match Dom.attr d i "srcset" with
        | Some v when Text.contains v "data:" ->
            Ctx.report c inline_assets ~el:i "The srcset embeds its candidates in the page."
              ~fix:
                "Ship srcset candidates as files, so the browser downloads only the one it shows."
        | _ -> ()
      in
      let finish () =
        List.iter
          (fun e ->
            if e.total > large_embed then
              Ctx.report c inline_assets
                (Printf.sprintf "An embedded %s takes %d bytes of the HTML across %d occurrence(s)."
                   e.mime e.total e.count)
                ~fix:"Let lfm pack it automatically, or ship the source as a file.")
          (Ctx.Fact.get c embeds)
      in
      { visit; finish })

(* ── perf.images ── *)

let dimension s = match Text.natural s with Some v -> v > 0 | None -> false

let images_check =
  Check.each "perf.images"
    ~media:(Check.Screen "downloads, weight and motion are a screen's: a PDF embeds what it prints")
    [ images ] ~tags:[ "img" ] (fun c i ->
      let d = Ctx.dom c in
      let report m fix = Ctx.report c images ~el:i m ~fix in
      if not (dimension (attr d i "width") && dimension (attr d i "height")) then
        report
          (Printf.sprintf "%s has no valid width and height to reserve its space." (Dom.label d i))
          "Set the image's intrinsic width and height, or reserve its aspect ratio in CSS.";
      let lazy_ = ci (attr d i "loading") "lazy" in
      if lazy_ && ci (attr d i "fetchpriority") "high" then
        report "The image is both lazy and high priority."
          "For the hero image drop loading=lazy; for one further down drop fetchpriority=high.";
      if
        lazy_
        && String.starts_with ~prefix:"data:" (attr d i "src")
        && String.length (attr d i "src") > large_embed
      then
        report "A lazy image's bytes are embedded in the HTML."
          "The bytes still arrive with the page: ship the image as a file to save the transfer.")

(* ── perf.viewport ── *)

let viewport_check =
  Check.elements "perf.viewport"
    ~media:(Check.Screen "downloads, weight and motion are a screen's: a PDF embeds what it prints")
    [ viewport ] ~tags:[ "meta" ] (fun c ->
      let d = Ctx.dom c in
      let found = ref [] in
      let visit i =
        if not (Dom.in_template d i) then
          match Dom.attr d i "name" with
          | Some n when ci (String.trim n) "viewport" -> found := i :: !found
          | _ -> ()
      in
      let finish () =
        match List.rev !found with
        | [] ->
            Ctx.report c viewport "The page has no mobile viewport."
              ~fix:"Add <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">."
        | all ->
            List.iteri
              (fun k i ->
                if k > 0 then
                  Ctx.report c viewport ~el:i "The page declares its viewport more than once."
                    ~fix:"Keep one.";
                List.iter
                  (fun part ->
                    match String.index_opt part '=' with
                    | Some e ->
                        let key = String.trim (String.sub part 0 e) in
                        let v =
                          String.trim (String.sub part (e + 1) (String.length part - e - 1))
                        in
                        if key = "user-scalable" && (v = "no" || v = "0") then
                          Ctx.report c viewport ~el:i "The viewport stops visitors from zooming."
                            ~fix:"Remove user-scalable, so visitors can enlarge text and controls."
                    | None -> ())
                  (String.split_on_char ',' (String.lowercase_ascii (attr d i "content"))))
              all
      in
      { visit; finish })

(* ── perf.budgets: the DOM's part ── *)

let budgets_check =
  Check.page "perf.budgets"
    ~media:(Check.Screen "downloads, weight and motion are a screen's: a PDF embeds what it prints")
    [ budgets ] (fun c ->
      let d = Ctx.dom c in
      let page = Ctx.page c in
      (* A page lfm builds takes its defaults from its intensity; any other is judged as
         balanced, Go lfm's defaults. *)
      let level = Option.value page.intensity ~default:Intensity.Balanced in
      let limit name default =
        match page.budget name with
        | Some v when v > 0 -> v
        | _ -> Option.value (Intensity.budget level name) ~default
      in
      let t = Ctx.Fact.get c Transfer.fact in
      let kib n = Printf.sprintf "%.1f KiB" (float n /. 1024.) in
      List.iter
        (fun (what, verb, field, value, default, fix) ->
          let limit = limit field default * 1024 in
          if value > limit then
            Ctx.report c budgets
              (Printf.sprintf "%s %s %s, over this page's budget of %s." what verb (kib value)
                 (kib limit))
              ~fix:
                (fix
                ^ Printf.sprintf " When the page needs more, raise budgets.%s in its lfm.json."
                    field))
        [
          ( "Its CSS",
            "is",
            "cssKiB",
            Transfer.total t Css (),
            20,
            "Remove unused styles and dependencies; moving CSS to a file changes caching, not its \
             size." );
          ( "Its JavaScript",
            "is",
            "jsKiB",
            Transfer.total t Js (),
            50,
            "Remove dependencies and startup work; moving code to a file does not remove its cost."
          );
          ( "The images a phone downloads",
            "are",
            "imageKiB",
            Transfer.total t Image (),
            3000,
            "Compress and resize images, and give large ones responsive candidates." );
          ( "Its video",
            "is",
            "videoKiB",
            Transfer.total t Video (),
            8000,
            "Shorten and re-encode video loops." );
          ( "The first screen's images and video",
            "are",
            "firstScreenKiB",
            Transfer.first_screen t,
            400,
            "Use a smaller first image or poster, and start video only when it is seen." );
        ];
      let n = Dom.length d in
      let depth = ref 0 in
      for i = 0 to n - 1 do
        if Dom.depth d i + 1 > !depth then depth := Dom.depth d i + 1
      done;
      List.iter
        (fun (what, field, value, limit, fix) ->
          if value > limit then
            Ctx.report c budgets
              (Printf.sprintf "The %s is %d, over this page's budget of %d." what value limit)
              ~fix:
                (fix
                ^ Printf.sprintf " When the page needs more, raise budgets.%s in its lfm.json."
                    field))
        [
          ("DOM's element count", "elements", n, limit "elements" 1500, "Remove repeated markup.");
          ("DOM's depth", "depth", !depth, limit "depth" 32, "Remove wrappers that do nothing.");
        ])

(* ── perf.image-assets ── *)

let image_assets_check =
  Check.page "perf.image-assets"
    ~media:(Check.Screen "downloads, weight and motion are a screen's: a PDF embeds what it prints")
    [ image_assets ] (fun c ->
      let d = Ctx.dom c in
      let page = Ctx.page c in
      let t = Ctx.Fact.get c Transfer.fact in
      let seen = Hashtbl.create 16 in
      let judge el ?authored url =
        match page.shipped url with
        | None -> ()
        | Some f ->
            let problems =
              List.filter_map Fun.id
                [
                  (if f.bytes > 512 * 1024 then
                     Some
                       (Printf.sprintf "%.0f KiB, over the 512 KiB an image may take"
                          (float f.bytes /. 1024.))
                   else None);
                  (match f.pixels with
                  | Some (w, h) when w > 4096 || h > 4096 || w * h > 12_000_000 ->
                      Some
                        (Printf.sprintf "%d×%d pixels, about %.0f MiB of memory decoded" w h
                           (float (w * h * 4) /. 1048576.))
                  | _ -> None);
                  (match (f.pixels, authored) with
                  | Some (w, h), Some (aw, ah) when f.bytes > 4096 && w > 2 * aw && h > 2 * ah ->
                      Some (Printf.sprintf "%d×%d, over twice the %d×%d it is shown at" w h aw ah)
                  | _ -> None);
                ]
            in
            let key = url ^ String.concat ";" problems in
            if problems <> [] && not (Hashtbl.mem seen key) then begin
              Hashtbl.replace seen key ();
              Ctx.report c image_assets ~el
                (Printf.sprintf "%s: %s." (Filename.basename url) (String.concat "; " problems))
                ~fix:
                  "Resize and re-export it for its largest real display size and pixel density, or \
                   add responsive candidates."
            end
      in
      List.iter
        (fun (i, urls) ->
          let authored =
            match (Dom.attr d i "width", Dom.attr d i "height") with
            | Some w, Some h -> (
                match (Text.natural w, Text.natural h) with
                | Some w, Some h when w > 0 && h > 0 -> Some (w, h)
                | _ -> None)
            | _ -> None
          in
          List.iteri
            (fun k u -> if k = List.length urls - 1 then judge i ?authored u else judge i u)
            urls)
        t.candidates;
      List.iter
        (fun (it : Transfer.item) -> if it.kind = Image && it.url <> "" then judge it.el it.url)
        t.items)

(* ── perf.video ── *)

let video_check =
  Check.each "perf.video"
    ~media:(Check.Screen "downloads, weight and motion are a screen's: a PDF embeds what it prints")
    [ video ] ~tags:[ "video" ] (fun c i ->
      let d = Ctx.dom c in
      if not (Dom.in_template d i) then begin
        let first = (Ctx.Fact.get c Sections.fact).of_el.(i) = 0 in
        let auto = Dom.has d i "autoplay" in
        if (not first) && (auto || ci (attr d i "preload") "auto") then
          Ctx.report c video ~el:i "Video below the first section downloads as the page loads."
            ~fix:
              "Drop autoplay, set preload=\"none\" and a poster, and start it when it scrolls into \
               view.";
        if auto && not (Dom.has d i "playsinline") then
          Ctx.report c video ~el:i "The autoplay video does not play inline."
            ~fix:"Set playsinline, so phones play it in the page."
      end)

let checks =
  [
    size_check;
    inline_check;
    images_check;
    viewport_check;
    budgets_check;
    image_assets_check;
    video_check;
  ]

(* ── Tests ── *)

let%fixture says s rule part = Probe.says checks s rule part
let%fixture quiet s rule = Probe.quiet checks s rule
let%fixture vp = {|<meta name="viewport" content="width=device-width, initial-scale=1">|}

let%test "size: a warning from 1.8 MB, an error above 2 MB [budget 150ms: two 2 MB pages]" =
  let page n = vp ^ "<p>" ^ String.make (n - String.length vp - 3) 'x' in
  says (page 1_850_000) "perf.html-heavy" "The HTML is 1850000 bytes"
  && quiet (page 1_850_000) "perf.html-size"
  && says (page 2_000_001) "perf.html-size" "limit 2000000"
  && quiet (page 2_000_001) "perf.html-heavy"
  && quiet (page 1_799_999) "perf.html-heavy"

let%test "embeds: a large data URL counted across its occurrences; srcset candidates" =
  let big = "data:image/png;base64," ^ String.make 20_000 'A' in
  says
    (vp ^ "<img src=\"" ^ big ^ "\" alt=a width=1 height=1><img src=\"" ^ big
   ^ "\" alt=a width=1 height=1>")
    "perf.inline-assets" "across 2 occurrence(s)"
  && says
       (vp ^ "<img srcset=\"data:image/png;base64,AAAA 1x\" src=a.png alt=a width=1 height=1>")
       "perf.inline-assets" "srcset"
  && quiet
       (vp ^ "<img src=\"" ^ big ^ "\" alt=a width=1 height=1><p>data:text</p>")
       "perf.inline-assets"

let%test "images: dimensions and consistent loading hints" =
  says (vp ^ "<img src=a.png>") "perf.images" "no valid width and height"
  && says (vp ^ "<img src=a.png width=0 height=10>") "perf.images" "no valid width"
  (* A width the browser does not read as one: OCaml's integer syntax is not HTML's. *)
  && says (vp ^ "<img src=a.png width=0x40 height=10>") "perf.images" "no valid width"
  && says
       (vp ^ "<img src=a.png width=1 height=1 loading=lazy fetchpriority=high>")
       "perf.images" "both lazy and high"
  && quiet (vp ^ "<img src=a.png width=640 height=480 loading=lazy>") "perf.images"

let%test "viewport: present once, zoom kept" =
  says "<p>x" "perf.viewport" "no mobile viewport"
  && says (vp ^ vp) "perf.viewport" "more than once"
  && says {|<meta name=viewport content="width=device-width, user-scalable=no">|} "perf.viewport"
       "zooming"
  && quiet vp "perf.viewport"

let%test "budgets: the DOM's size and depth, from config when set" =
  let many = vp ^ String.concat "" (List.init 1600 (fun _ -> "<i>x</i>")) in
  let deep = vp ^ String.concat "" (List.init 40 (fun _ -> "<div>")) in
  says many "perf.budgets" "element count is 1604"
  && says deep "perf.budgets" "depth is 42"
  && quiet (vp ^ "<p>x") "perf.budgets"
  && List.exists
       (fun (r, _) -> r = "perf.budgets")
       (match
          Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = vp ^ "<p>"; charset = None }) ]
        with
       | Ok [ ((), Ok d) ] ->
           Engine.run (Engine.plan checks)
             (Page.v
                ~budget:(fun k -> if k = "elements" then Some 3 else None)
                ~file:"p" ~bytes:"" d.nodes)
           |> List.map (fun (f : Diagnostic.t) -> (Rule_id.to_string f.rule, f.message))
       | _ -> [])

let%test "video: eager below the first section; autoplay inline" =
  says
    (vp
   ^ "<main><section><h2>a</h2></section><section><video autoplay muted \
      playsinline></video></section></main>")
    "perf.video" "below the first section"
  && says
       (vp ^ "<main><section><video autoplay muted></video></section></main>")
       "perf.video" "does not play inline"
  && quiet
       (vp
      ^ "<main><section><video autoplay muted playsinline></video></section><section><video \
         preload=none></video></section></main>")
       "perf.video"

(* What ships, for the asset tests: file name to size and pixels. *)
let%fixture shipping ?(styled = false) ?(budget = fun _ -> None) files s =
  let page = Probe.page ~styled s in
  let shipped u =
    List.find_map
      (fun (name, bytes, pixels) ->
        if String.ends_with ~suffix:("/" ^ name) u then Some { Page.bytes; pixels } else None)
      files
  in
  Engine.run (Engine.plan checks) { page with shipped; budget }
  |> List.map (fun (f : Diagnostic.t) -> (Rule_id.to_string f.rule, f.message))

let%fixture has l rule part = List.exists (fun (r, m) -> r = rule && Text.contains m part) l
let%fixture none l rule = not (List.exists (fun (r, _) -> r = rule) l)

let%test "byte budgets: CSS, JS, images, video and the first screen, from config when set" =
  let vp = "<meta name=viewport content=\"width=device-width, initial-scale=1\">" in
  let big_css = "<style>" ^ String.make (21 * 1024) ' ' ^ "</style>" in
  has (shipping [] (vp ^ big_css ^ "<p>x")) "perf.budgets" "Its CSS is 21.0 KiB"
  && has
       (shipping [ ("app.js", 60 * 1024, None) ] (vp ^ "<script src=/app.js></script><p>x"))
       "perf.budgets" "Its JavaScript is 60.0 KiB"
  && has
       (shipping
          [ ("hero.webp", 500 * 1024, Some (800, 600)) ]
          (vp ^ "<main><section><img src=/hero.webp alt=a width=400 height=300></section></main>"))
       "perf.budgets" "first screen's images and video are 500.0 KiB"
  && none
       (shipping
          ~budget:(fun k -> if k = "firstScreenKiB" then Some 600 else None)
          [ ("hero.webp", 500 * 1024, Some (800, 600)) ]
          (vp ^ "<main><section><img src=/hero.webp alt=a width=400 height=300></section></main>"))
       "perf.budgets"
  && has
       (shipping [ ("v.mp4", 9000 * 1024, None) ] (vp ^ "<video src=/v.mp4 preload=none></video>"))
       "perf.budgets" "Its video is"

let%test "the phone downloads the candidate its sizes ask for" =
  let vp = "<meta name=viewport content=\"width=device-width, initial-scale=1\">" in
  let files =
    [ ("s.webp", 100 * 1024, Some (400, 300)); ("l.webp", 3500 * 1024, Some (1600, 1200)) ]
  in
  let page w =
    vp
    ^ Printf.sprintf "<img src=/s.webp srcset=\"/s.webp 400w, /l.webp 1600w\" sizes=%dpx alt=a>" w
  in
  none (shipping files (page 150)) "perf.budgets"
  && has (shipping files (page 390)) "perf.budgets" "images a phone downloads are 3500.0 KiB"

let%test "image assets: bytes, pixels and sources twice their box" =
  let l =
    shipping
      [
        ("big.jpg", 600 * 1024, Some (1200, 800));
        ("huge.png", 100 * 1024, Some (5000, 3000));
        ("x.webp", 9000, Some (400, 400));
      ]
      "<img src=/big.jpg alt=a><img src=/s.webp srcset=\"/huge.png 2x\" alt=b><img src=/x.webp \
       width=100 height=100 alt=c>"
  in
  has l "perf.image-assets" "big.jpg: 600 KiB, over the 512 KiB"
  && has l "perf.image-assets" "huge.png: 5000×3000 pixels"
  && has l "perf.image-assets" "x.webp: 400×400, over twice the 100×100"
  && none
       (shipping
          [ ("ok.webp", 40 * 1024, Some (800, 600)) ]
          "<img src=/ok.webp width=400 height=300 alt=a>")
       "perf.image-assets"
