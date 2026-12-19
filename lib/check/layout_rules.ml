(* The layout family (6.5, tier 2): what the laid-out page shows at each screen size without
   scripts, read from the boxes Blitz computes. Each rule judges the light screens: phone, tablet
   and desktop. *)
open Layout_base

(* ── layout.unverified ── *)

let unverified_check =
  Check.page "layout.unverified"
    ~media:(Check.Screen "paper: printable.unsupported, with Frames.unsupported") [ unverified ]
    (fun c ->
      if Styles.available c then begin
        let d = Ctx.dom c in
        let n = Dom.length d in
        (* Each area once: the element that uses the feature, at any screen in light or dark. *)
        let found = Hashtbl.create 4 in
        List.iter
          (fun v ->
            let m = Frames.make c v in
            for i = 0 to n - 1 do
              match Frames.gap m i with
              | Some g when g.root = i -> Hashtbl.replace found i g.feature
              | _ -> ()
            done)
          Styles.all;
        let all = Hashtbl.fold (fun i f acc -> (i, f) :: acc) found [] |> List.sort compare in
        match all with
        | [] -> ()
        | (el, _) :: _ ->
            let shown =
              List.filteri (fun k _ -> k < 5) all
              |> List.map (fun (i, f) -> Printf.sprintf "%s uses %s" (Dom.label d i) f)
            in
            let more =
              match List.length all - 5 with
              | k when k > 0 -> Printf.sprintf "; and %d more" k
              | _ -> ""
            in
            Ctx.report c unverified ~el
              (Printf.sprintf
                 "Parts of the page are unverified, left out of the layout checks: %s%s."
                 (String.concat "; " shown) more)
              ~fix:
                "Check these areas by eye in a browser at phone and desktop width, or reach the \
                 same design without the feature; lfm judges them once its engine lays them out."
      end)

(* Scripts that reveal the heading: what the first screen lacks without them is this, not a page
   without a heading. *)
let no_script_heading =
  Check.page ~explains:headless "layout.no-script"
    ~media:
      (Check.Screen
         "screens scroll in frames; paper is judged page by page (printable.overflow, \
          printable.space, printable.safe-margin)") [ no_script ] (fun c ->
      match Styles.script c with
      | Some { off = _, false; on = _, true; _ } ->
          Ctx.report c no_script
            "Without JavaScript the first screen at 390×844 shows no legible main heading; with \
             it, it does."
            ~fix:"Render the heading visible in the HTML; let scripts enhance it, not reveal it."
      | _ -> ())

let no_script_words =
  Check.page "layout.no-script-words"
    ~media:
      (Check.Screen
         "screens scroll in frames; paper is judged page by page (printable.overflow, \
          printable.space, printable.safe-margin)") [ no_script ] (fun c ->
      match Styles.script c with
      | Some { off = off, _; on = on, _; _ } when on >= 40 && off * 2 < on ->
          Ctx.report c no_script
            (Printf.sprintf "Without JavaScript the page shows %d words; with it, %d." off on)
            ~fix:
              "Put the answer, the offer and the explanations in the HTML; let scripts compute and \
               enhance. Crawlers, assistants and readers whose script fails see only the HTML."
      | _ -> ())

let checks =
  [
    no_script_heading;
    no_script_words;
    unverified_check;
    Layout_boxes.overflow_check;
    Layout_boxes.first_screen_check;
    Layout_boxes.small_check;
    Layout_boxes.split_check;
    Layout_boxes.broken_check;
    Layout_frames.covered_check;
    Layout_frames.empty_check;
    Layout_contrast.contrast_check;
  ]

(* What tools and other checks read from the layout family. *)

type contrast = Layout_contrast.contrast = {
  ratio : float;
  said : unit -> string;
  need : float;
  variant : Styles.variant;
  flat : bool;
}

let contrast_of = Layout_contrast.contrast_of
let low_contrast = Layout_contrast.low_contrast
let legible = Layout_base.legible
let on_first_screen = Layout_boxes.on_first_screen
let control = Layout_boxes.control
let wide = Layout_boxes.wide
let headless = Layout_base.headless
let blank_first_screen = Layout_base.blank_first_screen

(* ── Tests ── *)

let%fixture says s rule part = Probe.says ~styled:true checks s rule part
let%fixture quiet s rule = Probe.quiet ~styled:true checks s rule
let%fixture page body = "<!doctype html><html lang=en><body style=\"margin:0\">" ^ body

let%test "overflow: a wide element scrolls the page; clipped, fixed and wrapped ones do not" =
  says
    (page "<h1>T</h1><div class=hero style=\"width:500px\">x</div>")
    "layout.overflow"
    "At 390×844 the page scrolls sideways: 500 px wide. Widest: <div.hero> (0 to 500 px)."
  && says
       (page "<div style=\"width:2000px\">x</div>")
       "layout.overflow" "Also at 768×1024 (2000 px) and 1440×900 (2000 px)."
  && says
       (page "<div style=\"width:200px;transform:translateX(300px)\">moved</div>")
       "layout.overflow" "(300 to 500 px)"
  && quiet
       (page
          "<div style=\"overflow-x:auto\"><table style=\"width:900px\"><tr><td>x</table></div><div \
           style=\"position:fixed;right:0;width:300px;transform:translateX(100%)\">menu</div><p>a \
           long paragraph that simply wraps at every width it is given, as text does</p>")
       "layout.overflow"
  && quiet
       (page "<style>body{overflow-x:hidden}</style><div style=\"width:600px\">x</div>")
       "layout.overflow"

let%test "overflow: what browsers fit or hide does not count (Blitz and Taffy as browsers lay out)"
    =
  (* A flex container in a narrow column fits the column and wraps its label (Taffy's fit-content
     patch); a noscript holds its markup as text and is hidden, as with scripts on. *)
  quiet
    (page
       "<div style=\"display:flex;gap:20px\"><p style=\"flex:1;margin:0\">An answer that takes \
        most of the row</p><div \
        style=\"display:flex;flex-direction:column;align-items:flex-start\"><a href=/x \
        style=\"display:inline-flex;padding:14px 22px\">Request offers \
        today</a></div></div><noscript><table><tr><td>an_unbreakable_line_of_markup_wider_than_any_phone</table></noscript>")
    "layout.overflow"

let%test "overflow: one finding names the outermost culprits, not each of their children" =
  match
    Probe.found ~styled:true checks
      (page "<div style=\"width:600px\"><p style=\"width:700px\">a</p><p>b</p></div>")
    |> List.filter (fun (r, _) -> r = "layout.overflow")
  with
  | [ (_, m) ] ->
      Lfm_base.Text.contains m "700 px wide. Widest: <div> (0 to 600 px)."
      && not (Lfm_base.Text.contains m "<p>")
  | _ -> false

let%test "first screen: a heading and an action above the fold, at every size" =
  quiet (page "<h1>Offer</h1><p>Read <a href=/buy>the offer</a>.</p>") "layout.first-screen"
  && says
       (page "<div style=\"height:1200px\"></div><h1>Offer</h1><a href=/buy>Buy</a>")
       "layout.first-screen"
       "The first screen shows no legible main heading at 390×844 and 768×1024 and 1440×900."
  && says
       (page "<h1>Offer</h1><div style=\"height:1200px\"></div><a href=/buy>Buy</a>")
       "layout.first-screen" "The first screen offers no link, button or field at 390×844"
  && says
       (page "<h1 style=\"opacity:.3\">Offer</h1><a href=/buy>Buy</a>")
       "layout.first-screen" "no legible main heading"
  && says
       (page
          "<style>@media (max-width:500px){.top{height:900px}}</style><div \
           class=top></div><h1>Offer</h1><button>Go</button>")
       "layout.first-screen" "no legible main heading at 390×844."
  && quiet (page "<h1>Offer</h1><input type=email aria-label=Mail>") "layout.first-screen"
  && says (page "<h1>Offer</h1><input type=hidden name=a>") "layout.first-screen" "offers no link"

let%test "first screen: a page without any h1 is left to seo.headings" =
  not
    (List.exists
       (fun (_, m) -> Lfm_base.Text.contains m "main heading")
       (Probe.found ~styled:true checks (page "<p>Text <a href=/x>link</a></p>")))

let%test "small text: every transform counts, CSS or SVG, and spans size as their text" =
  says
    (page "<h1>T</h1><p style=\"font-size:12px;transform:scale(.5)\">shrunk text</p>")
    "layout.small-text" "<p> (\"shrunk text\") at 6.0 px"
  && says
       (page
          "<h1>T</h1><svg viewBox=\"0 0 100 50\" width=\"100\"><g \
           style=\"transform:scale(.5)\"><text font-size=\"12\" y=\"20\">styled \
           shrink</text></g></svg>")
       "layout.small-text" "at 6.0 px"
  && says
       (page
          "<h1>T</h1><svg viewBox=\"0 0 200 50\" width=\"100\"><text font-size=\"16\" \
           y=\"20\"><tspan>span label</tspan></text></svg>")
       "layout.small-text" "<tspan> (\"span label\") at 8.0 px"
  && quiet
       (page "<h1>T</h1><p style=\"font-size:8px;transform:scale(2)\">grown text</p>")
       "layout.small-text"

let%test "small text: under 9 px where it renders, SVG drawings scaled; helpers and big text pass" =
  says
    (page "<h1>T</h1><p style=\"font-size:8px\">fine print</p>")
    "layout.small-text" "<p> (\"fine print\") at 8.0 px on 390×844"
  && says
       (page
          "<h1>T</h1><svg viewBox=\"0 0 100 50\" width=\"50\"><text font-size=\"12\">axis \
           label</text></svg>")
       "layout.small-text" "at 6.0 px"
  && says
       (page
          "<h1>T</h1><svg viewBox=\"0 0 100 50\" width=\"200\"><g transform=\"scale(.25)\"><text \
           font-size=\"12\">tiny label</text></g></svg>")
       "layout.small-text" "at 6.0 px"
  && says
       (page
          "<h1>T</h1><svg viewBox=\"0 0 400 310\" width=\"298\"><text font-size=\"12\">19 \
           Uhr</text></svg>")
       "layout.small-text" "at 8.9 px"
  && quiet
       (page
          "<h1>T</h1><svg viewBox=\"0 0 100 50\" width=\"200\"><text \
           font-size=\"12\">label</text></svg><p style=\"font-size:12px\">small print</p><span \
           style=\"position:absolute;width:1px;height:1px;overflow:hidden;font-size:4px\">screen \
           reader</span><p style=\"font-size:6px;opacity:0\">x y</p><p hidden \
           style=\"font-size:6px\">hidden</p><p style=\"font-size:8px\">x</p><svg viewBox=\"0 0 \
           640 310\" width=\"320\"><title>Long table for twenty</title><defs><text \
           font-size=\"10\">defined</text></defs></svg><noscript><p style=\"font-size:4px\">no \
           script</p></noscript>")
       "layout.small-text"
  && says
       (page "<style>@media (min-width:1000px){p{font-size:7px}}</style><h1>T</h1><p>wide only</p>")
       "layout.small-text" "at 7.0 px on 1440×900"

let%test "split: a number torn from its unit, a compound torn at its hyphen" =
  says
    (page "<h1>T</h1><p class=price style=\"width:3ch\">49 €</p>")
    "layout.split" "\"49 €\" in <p.price> at 390×844"
  && says (page "<h1>T</h1><p style=\"width:2ch\">E-Mail</p>") "layout.split" "\"E-Mail\" in <p>"
  && says (page "<h1>T</h1><p style=\"width:3ch\">€ 120</p>") "layout.split" "\"€ 120\""
  && quiet
       (page
          "<h1>T</h1><p style=\"width:3ch\">49&nbsp;€</p><p \
           style=\"width:2ch\">E\u{2011}Mail</p><p style=\"width:2ch\">5 mal</p><p \
           style=\"width:2ch;white-space:nowrap\">3 kg</p><p>a roomy line with 49 € and E-Mail on \
           it</p><p style=\"width:3ch;opacity:.1\">7 %</p>")
       "layout.split"

let%test
    "broken words: a word cut without a hyphen is named with its element and width; hyphenated, or \
     with room, it is quiet" =
  says
    (page
       "<h1>T</h1><p class=deal \
        style=\"width:60px;overflow-wrap:anywhere\">Versicherungsvergleich</p>")
    "layout.broken-words" "<p.deal> at 390×844"
  && quiet
       (page
          "<h1>T</h1><p lang=de \
           style=\"width:60px;hyphens:auto\">Versicherungsvergleich</p><p>Versicherungsvergleich \
           in a roomy line</p><p \
           style=\"width:40px;overflow-wrap:anywhere\">https://example.com/a/long/path</p>")
       "layout.broken-words"

let%test "covered: a pinned layer over text in every frame; passing under it is fine" =
  says
    (page
       "<header style=\"position:fixed;top:0;left:0;right:0;height:300px;background:#fff\"><a \
        href=/>Menu</a></header><h1 style=\"margin-top:100px\">Text always under the header</h1>")
    "layout.covered" "At 390×844 <header> covers the text of <h1> in every frame that shows it"
  && says
       (page
          "<h1>T</h1><section style=\"height:4000px\"><div \
           style=\"position:sticky;top:0;height:900px;background:#123\"></div><p \
           style=\"margin-top:1500px\">A caption under the stage</p></section>")
       "layout.covered" "<div> covers the text of <p>"
  && quiet
       (page
          "<header style=\"position:fixed;top:0;left:0;right:0;height:300px;background:#fff\"><a \
           href=/>Menu</a></header><div style=\"height:400px\"></div><h1>Below the header</h1><p \
           style=\"height:3000px\">Long text that scrolls under the header and out</p>")
       "layout.covered"
  && quiet
       (page
          "<header style=\"position:fixed;top:0;left:0;right:0;height:300px\"><a \
           href=/>Menu</a></header><h1 style=\"margin-top:100px\">Under a clear layer</h1><header \
           style=\"position:fixed;bottom:0;height:60px;background:#fff\">bar</header><p \
           style=\"position:fixed;bottom:10px\">Text beside a thin bar</p>")
       "layout.covered"

let%test "empty: stretches with nothing legible, or only faded content" =
  says
    (page "<h1>Title</h1><div style=\"height:3000px\"></div><p>The end</p>")
    "layout.empty" "no legible text or image at 390×844 from 422 to"
  && says
       (page
          "<h1>Title</h1><div style=\"height:1500px\"></div><p \
           style=\"opacity:.3;height:1000px\">faded words</p><div \
           style=\"height:1500px\"></div><p>The end</p>")
       "layout.empty" "only faded content at 390×844"
  (* A script that changes nothing: judged as served. *)
  && says
       (page "<h1>Title</h1><div style=\"height:3000px\"></div><p>The end</p><script>1</script>")
       "layout.empty" "no legible text or image at 390×844 from 422 to"
  && quiet
       (page
          ("<h1>Title</h1>"
          ^ String.concat "" (List.init 40 (fun _ -> "<p>An ordinary paragraph of reading.</p>"))))
       "layout.empty"

let%test
    "contrast: flat grounds composed in paint order, light and dark, large text at 3:1 [budget \
     100ms: five pages styled in seven variants]" =
  says
    (page "<h1>Title</h1><p style=\"color:#999\">grey words on white</p>")
    "layout.contrast" "<p> has 2.84:1 (#999999 on #ffffff), needs 4.5:1, at 390×844"
  && says
       (page
          "<h1>Title</h1><div style=\"background:#000\"><p style=\"color:#333\">dim on \
           black</p></div>")
       "layout.contrast" "(#333333 on #000000)"
  && says
       (page
          "<h1>Title</h1><p style=\"color:#fff;background:#000\">white <mark \
           style=\"background:#ff0;color:#fff\">highlighted words</mark></p>")
       "layout.contrast" "<mark> has 1.07:1"
  && says
       (page
          "<style>:root{color-scheme:light dark} @media \
           (prefers-color-scheme:dark){p{color:#444}}</style><h1>Title</h1><p>words in the \
           dark</p>")
       "layout.contrast" "(#444444 on #121212), needs 4.5:1, at 390×844 in dark"
  && quiet
       (page
          "<h1 style=\"color:#888;font-size:32px\">Large title</h1><p style=\"color:#333\">dark \
           words</p><p style=\"color:#eee;-webkit-text-fill-color:transparent\">filled by a \
           gradient</p>")
       "layout.contrast"

let%test "contrast: clipped helpers are not read; the body's ground covers the whole canvas" =
  quiet
    (page
       "<h1>Title</h1><legend \
        style=\"position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%);color:#fff\">Screen \
        reader label</legend><div \
        style=\"position:absolute;left:-10000px;width:1px;height:1px;overflow:hidden;color:#fff\">honeypot \
        field</div>")
    "layout.contrast"
  && quiet
       "<!doctype html><html lang=en><body \
        style=\"margin:0;background:#111;height:40px;color:#fff\"><h1>Title</h1><p \
        style=\"position:absolute;top:600px\">Far below the body's box</p>"
       "layout.contrast"

let%test
    "contrast: an inline ground covers its text's content area, not the line's leading around it" =
  quiet
    (page
       "<h1>Title</h1><div style=\"background:#1e415e;line-height:3\"><a href=/donate \
        style=\"background:#ffd343;color:#4d4d4d\">Donate today</a></div>")
    "layout.contrast"
  && says
       (page
          "<h1>Title</h1><div style=\"background:#1e415e;line-height:3\"><a href=/donate \
           style=\"background:#2b4f6e;color:#4d4d4d\">Donate today</a></div>")
       "layout.contrast" "(#4d4d4d on #2b4f6e)"
  (* An inline element's own gradient is the ground its text stands on, as painted. *)
  && says
       (page
          "<h1>Title</h1><div style=\"background:#fff;line-height:3\"><a href=/donate \
           style=\"background:linear-gradient(#2b4f6e,#1e415e);color:#4d4d4d;padding:4px \
           12px\">Donate today</a></div>")
       "layout.contrast" "#4d4d4d on an image or gradient"
  && quiet
       (page
          "<h1>Title</h1><div style=\"background:#1e415e;line-height:3\"><a href=/donate \
           style=\"background:linear-gradient(#ffdf76,#ffd343);color:#4d4d4d\">Donate \
           today</a></div>")
       "layout.contrast"

let%test "contrast: table rows and columns paint behind their cells" =
  quiet
    (page
       "<h1>Title</h1><div style=\"background:#f2f3f3\"><table><tr \
        style=\"background:#101112;color:#fff\"><th>Per person</th><td>46,27 \
        €</td></tr></table></div>")
    "layout.contrast"
  && says
       (page
          "<h1>Title</h1><table><colgroup><col style=\"background:#eee\"></colgroup><tr><td \
           style=\"color:#fff\">white on a light column</td></tr></table>")
       "layout.contrast" "(#ffffff on #eeeeee)"

let%test "contrast: filters judged as painted, the ink and its ground both through them" =
  (* An inverted box: black on white painted as white on black, which reads. *)
  quiet
    (page
       "<h1>Title</h1><div style=\"filter:invert(1);background:#fff;padding:20px\"><p \
        style=\"color:#000\">inverted words</p></div>")
    "layout.contrast"
  (* Grey made near white over white: unreadable, though its CSS colour reads. *)
  && says
       (page "<h1>Title</h1><p style=\"color:#777;filter:brightness(2.2)\">washed out words</p>")
       "layout.contrast" "on an image or gradient"
  (* An SVG filter named by CSS: the colour matrix turns red ink white. *)
  && says
       (page
          "<h1>Title</h1><svg width=0 height=0><filter id=w><feColorMatrix type=matrix values=\"0 \
           0 0 0 1 0 0 0 0 1 0 0 0 0 1 0 0 0 1 0\" /></filter></svg><p \
           style=\"color:#c00;filter:url(#w)\">whitened words</p>")
       "layout.contrast" "#ffffff on"

let%test "contrast: over gradients and images, the painted ground with the text left out" =
  says
    (page
       "<h1>Title</h1><div style=\"background:linear-gradient(#fff,#eee);padding:20px\"><p \
        style=\"color:#fff\">white on a light gradient</p></div>")
    "layout.contrast" "#ffffff on an image or gradient, as light as"
  && quiet
       (page
          "<h1>Title</h1><div style=\"background:linear-gradient(#000,#222);padding:20px\"><p \
           style=\"color:#fff\">white on a dark gradient</p></div>")
       "layout.contrast"
  (* Grain finer than the strokes averages out, as readers see it. *)
  && quiet
       (page
          "<h1>Title</h1><div style=\"background:repeating-linear-gradient(90deg,#000 0 1px,#fff \
           1px 4px);padding:20px\"><p style=\"color:#000;font-size:20px\">dark text on fine \
           grain</p></div>")
       "layout.contrast"

let%test
    "unverified: subgrid and multi-column layout are named, and left out of the checks; filters \
     and 3D perspectives are painted, so judged" =
  says
    (page
       "<h1>Title</h1><div style=\"display:grid;grid-template-columns:100px 200px\"><div \
        class=cards style=\"display:grid;grid-column:1/3;grid-template-columns:subgrid\"><p \
        style=\"width:900px\">wide inside the subgrid</p></div></div><div class=rules \
        style=\"columns:2\"><p>a</p><p>b</p></div>")
    "layout.unverified" "<div.cards> uses subgrid; <div.rules> uses multi-column layout (columns)"
  && quiet
       (page
          "<h1>Title</h1><div style=\"display:grid;grid-template-columns:100px 200px\"><div \
           style=\"display:grid;grid-column:1/3;grid-template-columns:subgrid\"><p \
           style=\"width:900px\">wide inside the subgrid</p></div></div>")
       "layout.overflow"
  && quiet
       (page
          "<h1>Title</h1><p>An ordinary page.</p><div \
           style=\"transform:translateZ(0)\">z</div><img alt=a style=\"filter:url(#warp) \
           blur(2px)\" width=10 height=10><div style=\"perspective:600px\"><p \
           style=\"transform:rotateY(30deg)\">turned</p></div>")
       "layout.unverified"

let%test
    "no script: a heading only scripts reveal, words only scripts write; the HTML holds them \
     [budget 150ms: scripted pages run and compared without scripts]" =
  let found = Probe.found ~styled:true checks in
  let words = String.concat " " (List.init 60 (fun k -> Printf.sprintf "w%d" k)) in
  let revealed =
    found
      "<!doctype html><html lang=en><style>.js-off h1{display:none}</style><body class=js-off><a \
       href=/x>Buy</a><h1>The offer</h1><script>document.body.className = ''</script>"
  in
  List.mem
    ( "layout.no-script",
      "Without JavaScript the first screen at 390×844 shows no legible main heading; with it, it \
       does." )
    revealed
  (* The missing heading is this, not a page without one. *)
  && (not
        (List.exists
           (fun (r, m) -> r = "layout.first-screen" && Lfm_base.Text.contains m "heading")
           revealed))
  && List.mem
       ("layout.no-script", "Without JavaScript the page shows 3 words; with it, 63.")
       (found
          ("<!doctype html><html lang=en><body><h1>The offer</h1><a href=/x>Buy</a><main \
            id=m></main><script>document.getElementById('m').textContent = '" ^ words ^ "'</script>"
          ))
  && not
       (List.exists
          (fun (r, _) -> r = "layout.no-script")
          (found
             ("<!doctype html><html lang=en><body><h1>The offer</h1><a href=/x>Buy</a><p>" ^ words
            ^ "</p><script>document.querySelector('p').classList.add('ready')</script>")))

let%test
    "empty with scripts: a reveal that fires is legible, one that never fires is not [budget \
     300ms: three scripted pages walked at three screen sizes]" =
  let page ~height script =
    "<!doctype html><html lang=en><style>body{margin:0}.r{opacity:0;transition:opacity \
     .5s}.r.in{opacity:1}</style><body><h1>T</h1><a href=/x>Go</a>"
    ^ String.concat ""
        (List.init 6 (fun k ->
             Printf.sprintf
               "<section class=r style=\"height:%dpx\"><h2>Part %d</h2><p>Text of this part to \
                read.</p></section>"
               height k))
    ^ "<script>" ^ script ^ "</script>"
  in
  let reveal threshold =
    Printf.sprintf
      "const io = new IntersectionObserver(es => es.forEach(e => { if (e.isIntersecting) \
       e.target.classList.add('in') }), { threshold: %s }); \
       document.querySelectorAll('.r').forEach(r => io.observe(r))"
      threshold
  in
  (* Served, every section is invisible; scrolled with the script, each fades in as it comes. *)
  says (page ~height:300 "console.log(1)") "layout.empty" "no legible text or image at 390×844"
  && quiet (page ~height:300 (reveal "0.2")) "layout.empty"
  (* Revealed once on load, the same at every size: judged as the scripts leave it. *)
  && quiet
       (page ~height:300 "document.querySelectorAll('.r').forEach(r => r.classList.add('in'))")
       "layout.empty"
  (* A section taller than the screen never shows all of itself: threshold 1 never fires. *)
  && says (page ~height:900 (reveal "1")) "layout.empty" "no legible text or image at 390×844 from"
