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
       width and height (lfm fills them for files it knows), and drop lazy on the hero image."

let viewport =
  Rule.define "perf.viewport" ~severity:Severity.Warning "One mobile viewport that keeps zoom."
    ~help:
      "Warns for a missing or repeated viewport meta tag and for user-scalable=no or 0. Without it \
       phones render a shrunken desktop page; without zoom, visitors with low vision cannot read \
       it. Use <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">."

let budgets =
  Rule.define "perf.budgets" ~severity:Severity.Warning
    "The DOM stays within its element and depth budgets."
    ~help:
      "Warns when the page has more than 1,500 elements or nests deeper than 32 levels, or what \
       budgets.elements and budgets.depth in lfm.json set. Each element costs memory, style and \
       layout time on a phone. Remove repeated markup and needless wrappers."

let video =
  Rule.define "perf.video" ~severity:Severity.Warning
    "Video below the first section loads on demand; autoplay video plays inline."
    ~help:
      "Warns when video below the first content section has autoplay or preload=auto, and for \
       autoplay without playsinline. Eager downloads delay the first screen, and phones open \
       autoplay video full screen without playsinline. Use a poster, preload=\"none\" and start \
       playback when it scrolls into view; set muted and playsinline."

let rules = [ html_size; html_heavy; inline_assets; images; viewport; budgets; video ]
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
  Check.page "perf.html-size" [ html_size; html_heavy ] (fun c ->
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
  Check.elements "perf.inline-assets" [ inline_assets ] ~tags:[ "img"; "source" ] (fun c ->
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

let dimension s =
  match int_of_string_opt (String.trim s) with Some v when v > 0 -> true | _ -> false

let images_check =
  Check.each "perf.images" [ images ] ~tags:[ "img" ] (fun c i ->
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
  Check.elements "perf.viewport" [ viewport ] ~tags:[ "meta" ] (fun c ->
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
  Check.page "perf.budgets" [ budgets ] (fun c ->
      let d = Ctx.dom c in
      let page = Ctx.page c in
      let limit name default =
        match page.budget name with Some v when v > 0 -> v | _ -> default
      in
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

(* ── perf.video ── *)

let video_check =
  Check.each "perf.video" [ video ] ~tags:[ "video" ] (fun c i ->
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

let checks = [ size_check; inline_check; images_check; viewport_check; budgets_check; video_check ]

(* ── Tests ── *)

let%fixture says s rule part = Probe.says checks s rule part
let%fixture quiet s rule = Probe.quiet checks s rule
let%fixture vp = {|<meta name="viewport" content="width=device-width, initial-scale=1">|}

let%test "size: a warning from 1.8 MB, an error above 2 MB" =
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
