(* perf.fonts: the page's @font-face rules, as the browser parsed them (from Stylo, imports and
   conditional blocks included), and its font preloads. Each source is identified by its bytes,
   never by its name: what ships at the URL, or what a data: URL holds. *)
open Lfm_base

let fonts =
  Rule.define "perf.fonts" ~severity:Severity.Warning
    "@font-face rules, font formats and font preloads are complete and consistent."
    ~help:
      "Warns for @font-face rules without a usable family or source, with font-display missing, \
       auto or block, sources whose format() disagrees with their bytes, no WOFF2 source, preloads \
       with the wrong as, type or CORS mode or for no face the page's CSS uses, and more than two \
       font preloads. The rules are read as the browser parses them, so a descriptor it drops \
       counts as missing. Broken faces fall back silently, invisible text waits for the download, \
       and wrong preloads fetch a font twice or delay critical CSS. Serve WOFF2, choose \
       font-display deliberately, preload only the faces needed immediately with as=font \
       crossorigin, and match the exact URL used in CSS."

let font_assets =
  Rule.define "perf.font-assets" ~severity:Severity.Warning
    "Font files stay within 128 KiB each and 256 KiB in total, and browsers can read them."
    ~help:
      "Warns when a font file the page's @font-face rules load exceeds 128 KiB, when all of them \
       together exceed 256 KiB, when a file declares more than 8 MiB of uncompressed font data, \
       and when its container is broken (tables outside the file, wrong lengths, an unknown \
       signature). Text waits for these downloads or reflows after them on slow connections, and a \
       broken font falls back silently. Drop unused families and weights, or use WOFF2 language \
       subsets where the licence allows."

let glyphs =
  Rule.define "layout.glyphs" ~severity:Severity.Warning
    "Every character is drawn in the font its element names."
    ~help:
      "Warns when text uses characters its first font-family (one the page declares with \
       @font-face) has no glyph for at the weight and style in use, such as umlauts, quotes, \
       currency signs or arrows outside a subset or its unicode-range. Browsers then draw those \
       characters in the next font of the list or a system font: letters of another shape and \
       weight in the middle of a word. Use a font file or subset that covers the characters, widen \
       the face's unicode-range, or set the characters in a face that has them."

let rules = [ fonts; font_assets; glyphs ]

(* ── Font files, by their first bytes ── *)

open Font_file

let kind_name = Font_file.name
let sniff = Font_file.kind

(* A format() hint names these bytes: TrueType and OpenType hints are interchangeable. *)
let matches hint k =
  let hint = String.lowercase_ascii hint in
  let hint =
    if String.ends_with ~suffix:"-variations" hint then
      String.sub hint 0 (String.length hint - String.length "-variations")
    else hint
  in
  match (hint, k) with
  | ("truetype" | "opentype"), (Truetype | Opentype) -> true
  | h, k -> h = kind_name k

let mime_matches mime k =
  let mime =
    String.lowercase_ascii
      (String.trim
         (match String.index_opt mime ';' with Some i -> String.sub mime 0 i | None -> mime))
  in
  match k with
  | Woff2 -> mime = "font/woff2"
  | Woff -> mime = "font/woff" || mime = "application/font-woff"
  | Truetype -> mime = "font/ttf" || mime = "application/x-font-ttf"
  | Opentype -> mime = "font/otf" || mime = "application/x-font-opentype"
  | Collection -> mime = "font/collection"

(* ── The check ── *)

(* HTML elements by interned tag: an integer compare, and a misspelt name fails at start-up. *)
let t_link = Tag.v "link"

let rel d i token =
  List.exists (Text.equal_ci token) (Text.words (Option.value ~default:"" (Dom.attr d i "rel")))

let without_fragment u = match String.index_opt u '#' with Some k -> String.sub u 0 k | None -> u

let check =
  Check.page "perf.fonts" [ fonts ] (fun c ->
      (* Faces come from the styles: without them, a preloaded font has nothing to be held to. *)
      if Ctx.styles c = None then ()
      else
        let d = Ctx.dom c in
        let resolve u =
          match Ctx.resolve c u with Some h -> Href.href (Href.without_fragment h) | None -> u
        in
        (* What a source holds: [None] when lfm cannot read it (another origin). *)
        let kinds = Hashtbl.create 8 in
        let kind_of url =
          match Hashtbl.find_opt kinds url with
          | Some k -> k
          | None ->
              let bytes =
                if String.starts_with ~prefix:"data:" (String.lowercase_ascii url) then
                  Value.data_payload url
                else (Ctx.page c).asset (without_fragment url)
              in
              let k = Option.map sniff bytes in
              Hashtbl.replace kinds url k;
              k
        in
        let faces = Styles.faces c in
        (* Every URL a face loads, with the faces that load it. *)
        let used = Hashtbl.create 8 in
        List.iter
          (fun (f : Lfm_native.Style.face) ->
            List.iter
              (function
                | Lfm_native.Style.Url { url; _ } -> Hashtbl.add used (without_fragment url) f
                | Local _ -> ())
              f.sources)
          faces;
        List.iter
          (fun (f : Lfm_native.Style.face) ->
            let problems = ref [] in
            let say p = problems := p :: !problems in
            if f.family = "" then say "no valid font-family, so no text can use this face";
            if f.sources = [] then say "no valid src (url() or local()), so the face never loads";
            let urls =
              List.filter_map
                (function Lfm_native.Style.Url { url; format } -> Some (url, format) | _ -> None)
                f.sources
            in
            let woff2 = ref false and unread = ref false in
            List.iter
              (fun (url, format) ->
                if String.starts_with ~prefix:"woff2" (String.lowercase_ascii format) then
                  woff2 := true;
                match kind_of url with
                | Some (Some k) ->
                    if k = Woff2 then woff2 := true;
                    if format <> "" && not (matches format k) then
                      say
                        (Printf.sprintf
                           "format(%s) disagrees with the %s bytes of %s, so browsers may skip it"
                           (Text.quote format) (kind_name k) (Filename.basename url))
                | Some None ->
                    say
                      (Printf.sprintf "%s is not a font file browsers read" (Filename.basename url))
                | None -> unread := true)
              urls;
            if urls <> [] then begin
              (match f.display with
              | "" | "auto" | "block" ->
                  say
                    (Printf.sprintf
                       "font-display is %s, so text stays invisible while the font loads"
                       (if f.display = "" then "auto (not set)" else f.display))
              | _ -> ());
              if (not !woff2) && not !unread then say "no WOFF2 source, the smallest format"
            end;
            if !problems <> [] then
              let where =
                if Some f.sheet = Styles.base c || f.sheet = "" then ""
                else
                  let path = match Href.parse f.sheet with Ok h -> h.path | Error _ -> f.sheet in
                  Printf.sprintf " in %s line %d" path f.line
              in
              Ctx.report c fonts
                ?el:(if f.owner >= 0 then Some f.owner else None)
                (Printf.sprintf "@font-face %s%s: %s."
                   (if f.family = "" then "(unnamed)" else f.family)
                   where
                   (String.concat "; " (List.rev !problems)))
                ~fix:
                  "Serve a WOFF2 source with a matching format(), name one family, and choose \
                   font-display deliberately: swap shows text at once and may shift layout, \
                   optional keeps the fallback on slow connections.")
          faces;
        (* Stylesheets lfm cannot read (another origin) may use any preloaded font. *)
        let unknown_css = ref false and preloads = ref 0 in
        for i = 0 to Dom.length d - 1 do
          if Dom.is d i t_link && not (Dom.inactive d i) then begin
            let href = Option.value ~default:"" (Dom.attr d i "href") in
            if rel d i "stylesheet" && (Ctx.page c).asset (resolve href) = None then
              unknown_css := true
          end
        done;
        for i = 0 to Dom.length d - 1 do
          if Dom.is d i t_link && (not (Dom.inactive d i)) && rel d i "preload" then begin
            let href = Option.value ~default:"" (Dom.attr d i "href") in
            let url = resolve href in
            let faces = Hashtbl.find_all used url in
            let as_ = Option.value ~default:"" (Dom.attr d i "as") in
            if not (Text.equal_ci as_ "font") then
              begin if faces <> [] then
                Ctx.report c fonts ~el:i
                  (Printf.sprintf
                     "This preload of a font the CSS uses has as=%s; CSS reuses only as=font."
                     (Text.quote as_))
                  ~fix:"Set as=\"font\" with crossorigin, or drop the preload."
              end
            else begin
              incr preloads;
              let problems = ref [] in
              let say p = problems := p :: !problems in
              (match Dom.attr d i "crossorigin" with
              | _ when not (Dom.has d i "crossorigin") ->
                  say "no crossorigin, so CSS cannot reuse it and the font downloads twice"
              | Some v when Text.equal_ci (String.trim v) "use-credentials" ->
                  say "crossorigin=use-credentials, but CSS fetches fonts anonymously"
              | _ -> ());
              (match (Dom.attr d i "type", kind_of url) with
              | Some t, Some (Some k) when not (mime_matches t k) ->
                  say
                    (Printf.sprintf "type=%s disagrees with its %s bytes, so browsers may skip it"
                       (Text.quote t) (kind_name k))
              | _ -> ());
              if faces = [] then
                begin if not !unknown_css then
                  say "no @font-face of the page loads this URL, so it is downloaded for nothing"
                end
              else if
                List.exists
                  (fun (f : Lfm_native.Style.face) ->
                    f.unicode_range <> "" || f.conditional
                    || List.exists
                         (function Lfm_native.Style.Local _ -> true | _ -> false)
                         f.sources)
                  faces
              then
                say
                  "its face is chosen by unicode-range, local() or a condition, which a preload \
                   bypasses";
              if !problems <> [] then
                Ctx.report c fonts ~el:i
                  ("Font preload: " ^ String.concat "; " (List.rev !problems) ^ ".")
                  ~fix:
                    "Preload only fonts needed immediately, with as=\"font\", crossorigin and the \
                     exact URL the CSS uses."
            end
          end
        done;
        if !preloads > 2 then
          Ctx.report c fonts
            (Printf.sprintf
               "%d font preloads compete with the CSS and the largest image for the first screen."
               !preloads)
            ~fix:"Keep at most two: the faces the first screen shows.")

(* ── perf.font-assets: the files themselves ── *)

let assets_check =
  Check.page "perf.font-assets" [ font_assets ] (fun c ->
      let seen = Hashtbl.create 4 in
      let files =
        List.concat_map
          (fun (f : Lfm_native.Style.face) ->
            List.filter_map
              (function
                | Lfm_native.Style.Url { url; _ } ->
                    let url = without_fragment url in
                    if Hashtbl.mem seen url then None
                    else begin
                      Hashtbl.replace seen url ();
                      let bytes =
                        if String.starts_with ~prefix:"data:" (String.lowercase_ascii url) then
                          Value.data_payload url
                        else (Ctx.page c).asset url
                      in
                      Option.map (fun b -> (url, f.owner, b)) bytes
                    end
                | Local _ -> None)
              f.sources)
          (Styles.faces c)
      in
      let label url =
        if String.starts_with ~prefix:"data:" (String.lowercase_ascii url) then "An embedded font"
        else Filename.basename url
      in
      let total = ref 0 in
      List.iter
        (fun (url, owner, b) ->
          let n = String.length b in
          total := !total + n;
          let i = Font_file.inspect b in
          let problems =
            List.filter_map Fun.id
              [
                Option.map (fun s -> "browsers may refuse it: " ^ s) i.issue;
                (if n > 128 * 1024 then
                   Some
                     (Printf.sprintf "%.1f KiB, over the 128 KiB a font may take"
                        (float n /. 1024.))
                 else None);
                (if i.sfnt_bytes > 8 * 1024 * 1024 then
                   Some
                     (Printf.sprintf "it unpacks to %.1f MiB of font data"
                        (float i.sfnt_bytes /. 1048576.))
                 else None);
              ]
          in
          if problems <> [] then
            Ctx.report c font_assets
              ?el:(if owner >= 0 then Some owner else None)
              (Printf.sprintf "%s: %s." (label url) (String.concat "; " problems))
              ~fix:
                "Re-export it as WOFF2 from a source browsers read, keep only the weights and \
                 scripts the page uses, and subset it where the licence allows.")
        files;
      if !total > 256 * 1024 then
        Ctx.report c font_assets
          (Printf.sprintf "The page's fonts total %.1f KiB, over the 256 KiB budget for fonts."
             (float !total /. 1024.))
          ~fix:"Drop families and weights the page can do without, or use language subsets.")

(* Each character of a string, as its own UTF-8 string. *)
let chars_of s =
  let rec go i acc =
    if i >= String.length s then List.rev acc
    else
      let n = Uchar.utf_decode_length (String.get_utf_8_uchar s i) in
      go (i + n) (String.sub s i n :: acc)
  in
  go 0 []

(* What a first family lacks, from the layout (Lfm_native.Style.glyphs): one finding per family and
   the font that draws instead, naming the characters and the first elements. *)
let glyphs_check =
  Check.page "layout.glyphs" [ glyphs ] (fun c ->
      match Ctx.styles c with
      | None -> ()
      | Some st ->
          let d = Ctx.dom c in
          let groups = Hashtbl.create 4 and order = ref [] in
          List.iter
            (fun (g : Lfm_native.Style.glyph) ->
              if g.el < Dom.length d && not (Dom.reasoned d g.el) then begin
                let k = (g.first, g.drawn) in
                if not (Hashtbl.mem groups k) then order := k :: !order;
                let els, chars = Option.value ~default:([], "") (Hashtbl.find_opt groups k) in
                let chars =
                  List.fold_left
                    (fun acc u -> if Text.contains acc u then acc else acc ^ u)
                    chars (chars_of g.chars)
                in
                Hashtbl.replace groups k ((if List.mem g.el els then els else els @ [ g.el ]), chars)
              end)
            (Lfm_native.Style.glyphs st);
          List.iter
            (fun ((first, drawn) as k) ->
              let els, chars = Hashtbl.find groups k in
              (* Elements by their label, counted: "<span> ×3" rather than three of the same. *)
              let labels =
                List.fold_left
                  (fun acc i ->
                    let l = Dom.label d i in
                    match List.assoc_opt l acc with
                    | Some n -> (l, n + 1) :: List.remove_assoc l acc
                    | None -> acc @ [ (l, 1) ])
                  [] els
              in
              let named =
                List.map (fun (l, n) -> if n = 1 then l else Printf.sprintf "%s ×%d" l n) labels
              in
              let shown = List.filteri (fun i _ -> i < 2) named in
              let spaced = String.concat " " (chars_of chars) in
              Ctx.report c glyphs ~el:(List.hd els)
                (Printf.sprintf "%s has no glyph for %s, so %s draws %s in %s%s." first spaced
                   (if drawn = "" then "another font" else drawn)
                   (if Utf8.length chars = 1 then "it" else "them")
                   (String.concat " and " shown)
                   (if List.length named > 2 then
                      Printf.sprintf " and %d more" (List.length named - 2)
                    else ""))
                ~fix:
                  "Use a font file or subset that covers these characters, widen the face's \
                   unicode-range, or set them in a face that has them.")
            (List.rev !order))

let checks = [ check; assets_check; glyphs_check ]

(* ── Tests: through the parser and the style engine, with fonts that ship ── *)

let%fixture found ?(rule = "perf.fonts") ?(files = []) s =
  let page = Probe.page ~styled:true ~files s in
  let assets = List.map (fun (f : Lfm_native.Style.file) -> (f.url, f.data)) files in
  Engine.run (Engine.plan checks) { page with asset = (fun u -> List.assoc_opt u assets) }
  |> List.filter_map (fun (f : Diagnostic.t) ->
      if Rule_id.to_string f.rule = rule then Some f.message else None)

let%fixture says ?files s part = List.exists (fun m -> Text.contains m part) (found ?files s)
let%fixture quiet ?files s = found ?files s = []

let%fixture files () =
  [
    { Lfm_native.Style.url = "https://x.dev/p/a.woff2"; data = "wOF2" ^ String.make 60 '\000' };
    { url = "https://x.dev/p/a.ttf"; data = "\x00\x01\x00\x00" ^ String.make 60 '\000' };
  ]

let%test "faces: family, source, display, format and WOFF2" =
  quiet ~files:(files ())
    "<style>@font-face{font-family:A;src:url(a.woff2) \
     format('woff2');font-display:swap}</style><p>x"
  && says ~files:(files ()) "<style>@font-face{font-family:A;src:url(a.woff2)}</style><p>x"
       "font-display is auto (not set)"
  && says ~files:(files ())
       "<style>@font-face{font-family:A;src:url(a.ttf);font-display:swap}</style><p>x"
       "no WOFF2 source"
  && says ~files:(files ())
       "<style>@font-face{font-family:A;src:url(a.ttf) \
        format('woff2');font-display:swap}</style><p>x"
       "format(\"woff2\") disagrees with the truetype bytes of a.ttf"
  && says ~files:(files ()) "<style>@font-face{src:url(a.woff2);font-display:swap}</style><p>x"
       "(unnamed): no valid font-family"
  && says ~files:(files ())
       "<style>@font-face{font-family:A;src:nonsense;font-display:swap}</style><p>x" "no valid src"
  && says ~files:(files ())
       "<style>@font-face{font-family:A;src:url(a.woff2);font-display:bogus}</style><p>x"
       "font-display is auto"
  && quiet
       "<style>@font-face{font-family:A;src:url(https://fonts.other.dev/a.ttf);font-display:swap}</style><p>x"

let%test "font files: size, total and broken containers" =
  let big = "wOF2" ^ String.make (130 * 1024) '\000' in
  let files =
    [
      { Lfm_native.Style.url = "https://x.dev/p/big.woff2"; data = big };
      { url = "https://x.dev/p/b.woff2"; data = "wOF2" ^ String.make (200 * 1024) '\000' };
    ]
  in
  let msgs =
    found ~rule:"perf.font-assets" ~files
      "<style>@font-face{font-family:A;src:url(big.woff2) format('woff2');font-display:swap} \
       @font-face{font-family:B;src:url(b.woff2) format('woff2');font-display:swap}</style><p>x"
  in
  List.exists (fun m -> Text.contains m "big.woff2: browsers may refuse it") msgs
  && List.exists (fun m -> Text.contains m "130.0 KiB, over the 128 KiB") msgs
  && List.exists (fun m -> Text.contains m "fonts total 330") msgs
  && found ~rule:"perf.font-assets"
       "<style>@font-face{font-family:A;src:url(https://fonts.other.dev/a.woff2);font-display:swap}</style><p>x"
     = []

let%test "preloads: as, crossorigin, type, use and count" =
  let face = "<style>@font-face{font-family:A;src:url(a.woff2);font-display:swap}</style>" in
  quiet ~files:(files ())
    (face ^ "<link rel=preload href=a.woff2 as=font type=font/woff2 crossorigin><p>x")
  && says ~files:(files ()) (face ^ "<link rel=preload href=a.woff2 as=font><p>x") "no crossorigin"
  && says ~files:(files ())
       (face ^ "<link rel=preload href=a.woff2 as=fetch crossorigin><p>x")
       "has as=\"fetch\""
  && says ~files:(files ())
       (face ^ "<link rel=preload href=a.woff2 as=font type=font/ttf crossorigin><p>x")
       "type=\"font/ttf\" disagrees"
  && says ~files:(files ())
       (face ^ "<link rel=preload href=a.ttf as=font crossorigin><p>x")
       "downloaded for nothing"
  && says ~files:(files ())
       (face
       ^ String.concat ""
           (List.init 3 (fun k ->
                Printf.sprintf "<link rel=preload href=a.woff2?%d as=font crossorigin>" k))
       ^ "<p>x")
       "3 font preloads"

let%test
    "glyphs: a character the first family lacks is named with its elements; a covered one, and an \
     invisible one (a bidi isolate), are quiet [budget 300ms: three pages styled with a real font]"
    =
  let font = Option.get (Fs.read "testdata/atkinson-hyperlegible-next.woff2") in
  let files = [ { Lfm_native.Style.url = "https://x.dev/p/a.woff2"; data = font } ] in
  let page range =
    Printf.sprintf
      "<style>@font-face{font-family:Atk;src:url(a.woff2) \
       format('woff2');font-display:swap%s}body{font-family:Atk,serif}</style><h1>Bierg\xc3\xa4rten</h1><p>M\xc3\xbcll \
       \xe2\x81\xa6ok\xe2\x81\xa9 \xe2\x86\x97</p>"
      range
  in
  let ascii = found ~rule:"layout.glyphs" ~files (page ";unicode-range:U+41-5A,U+61-7A,U+20") in
  let whole = found ~rule:"layout.glyphs" ~files (page "") in
  (match ascii with
    | [ m ] ->
        Text.contains m "Atk has no glyph for \xc3\xa4 \xc3\xbc \xe2\x86\x97"
        && Text.contains m "<h1> and <p>"
    | _ -> false)
  (* Umlauts are in the font; the arrow is not. *)
  &&
  match whole with
  | [ m ] -> Text.contains m "no glyph for \xe2\x86\x97, so another font draws it in <p>"
  | _ -> false
