(* The design family (section 13): the look of generated pages, read from computed styles at every
   viewport and scheme. One analysis per page finds signals: a strong one is a recognisable stock
   signature and an error of its rule; a weak one is common in generated pages and in deliberate
   design alike, so it only counts towards design.defaults. An element under data-reason is exempt
   and counted as justified. Ported from Go lfm's rules_design.go, its stock lists included. *)
open Design_base

(* ── The page's facts ── *)

type facts = { signals : signal list; justified : int }

let analyse c =
  let d = Ctx.dom c in
  let n = Dom.length d in
  let seen_as = Styles.variants c in
  let shown =
    Array.init n (fun i ->
        (not (Dom.in_template d i))
        && (not (Dom.closed d i))
        && List.exists (fun v -> Styles.rendered c v i) seen_as)
  in
  let same v k =
    let rec go i = i >= n || (Styles.row c v i = Styles.row c k i && go (i + 1)) in
    go 0
  in
  let variants =
    List.rev
      (List.fold_left
         (fun kept v -> if List.exists (same v) kept then kept else v :: kept)
         [] seen_as)
  in
  let a =
    {
      c;
      d;
      n;
      shown;
      variants;
      texts = Array.make n None;
      kid_lists = Array.make n None;
      class_lists = Array.make n None;
      signals = [];
      justified = Hashtbl.create 4;
      seen = Hashtbl.create 16;
      colors = Lfm_base.Strings.Tbl.create 64;
    }
  in
  List.iter
    (fun (name, check) -> Lfm_base.Prof.tally ("design " ^ name) (fun () -> check a))
    [
      ("palette_check", Design_colour.palette_check);
      ("gradient_text_check", Design_colour.gradient_text_check);
      ("glow_check", Design_colour.glow_check);
      ("eyebrows_check", Design_type.eyebrows_check);
      ("type_check", Design_type.type_check);
      ("emoji_check", Design_type.emoji_check);
      ("hero_check", Design_sections.hero_check);
      ("grids_check", Design_sections.grids_check);
      ("numbering_check", Design_sections.numbering_check);
      ("stripes_check", Design_colour.stripes_check);
      ("glass_check", Design_colour.glass_check);
      ("surfaces_check", Design_colour.surfaces_check);
      ("motion_check", Design_sections.motion_check);
      ("arrows_check", Design_type.arrows_check);
      ("chrome_check", Design_type.chrome_check);
      ("mono_check", Design_type.mono_check);
      ("proof_check", Design_sections.proof_check);
      ("sections_check", Design_sections.sections_check);
      ("contrast_check", Design_colour.contrast_check);
      ("kit_check", Design_colour.kit_check);
    ];
  (* A page without any image, video, canvas or drawing is a default only with others:
     deliberately typographic pages stay quiet alone. *)
  if not (Design_sections.imagery a) then add a defaults "imageless page";
  let by_place s = match s.el with Some i -> i | None -> -1 in
  {
    signals = List.stable_sort (fun x y -> compare (by_place x) (by_place y)) (List.rev a.signals);
    justified = Hashtbl.length a.justified;
  }

let facts = Ctx.Fact.v "design" analyse

(* ── Reporting ── *)

let kinds l = String.concat ", " (List.sort_uniq compare l)

let check =
  Check.page "design" ~media:Check.Both rules (fun c ->
      if Styles.available c then begin
        let f = Ctx.Fact.get c facts in
        List.iter
          (fun s ->
            if s.strong then
              Ctx.report c s.rule ?el:s.el s.message
                ~fix:(s.fix ^ " Deliberate? Add data-reason=\"why\" to the element."))
          f.signals;
        (* A rule the project turned off does not count towards the combination. *)
        let live = List.filter (fun s -> Ctx.enabled c s.rule) f.signals in
        let strong =
          List.sort_uniq compare
            (List.filter_map (fun s -> if s.strong then Some s.kind else None) live)
        in
        let weak =
          List.sort_uniq compare
            (List.filter_map
               (fun s -> if s.strong || List.mem s.kind strong then None else Some s.kind)
               live)
        in
        let total = List.length strong + List.length weak in
        if total >= 4 && (strong <> [] || List.length weak >= 5) then
          Ctx.report c defaults
            (Printf.sprintf
               "%d generator-default signals combine on %s%s%s. The combination is what %s \
                recognise as generated.%s"
               total (Ctx.this c)
               (if strong = [] then "" else "; reported: " ^ kinds strong)
               (if weak = [] then "" else "; weaker, review in context: " ^ kinds weak)
               (Ctx.readers c)
               (if f.justified > 0 then
                  Printf.sprintf " %d further signals are justified by data-reason." f.justified
                else ""))
            ~fix:
              "Decide palette, type, shape, motion and layout from the subject in the brief; keep \
               each listed pattern only with a reason."
      end)

let checks = [ check ]

(* ── Tests: through the real parser and style engine ── *)

let%fixture says s rule part = Probe.says ~styled:true checks s rule part
let%fixture quiet s rule = Probe.quiet ~styled:true checks s rule

let%test "palette: stock accents in any notation, violet gradients, dark scheme; real colours pass"
    =
  says "<style>a{color:#6366f1}</style><a href=/x>Buy</a>" "design.palette" "indigo-500"
  && says "<style>.b{background:oklch(60.6% 0.25 292.717)}</style><p class=b>x" "design.palette"
       "violet-500"
  && says "<style>:root{--a:#4f46e5} .b{border:2px solid var(--a)}</style><p class=b>x"
       "design.palette" "indigo-600 #4f46e5 (border-color)"
  && says
       "<style>.h{background:linear-gradient(135deg,#7c3aed,#db2777)}</style><div class=h>x</div>"
       "design.palette" "Violet gradient on <div.h>"
  && says "<style>@media (prefers-color-scheme:dark){p{color:#a78bfa}}</style><p>x" "design.palette"
       "in the dark scheme"
  && quiet
       "<style>a{color:#1d4e3a} .h{background:linear-gradient(#5b21b6,#f59e0b)}</style><a \
        href=/x>Buy</a><div class=h>x</div>"
       "design.palette"
  && quiet "<style>a{color:#6366f1}</style><a href=/x data-reason=\"R3: the brand's ink\">B</a>"
       "design.palette"

let%test "gradient text and glows read what renders" =
  let gt =
    "background:linear-gradient(90deg,#0a0,#00a);-webkit-background-clip:text;color:transparent"
  in
  says
    ("<style>h1 span{" ^ gt ^ "}</style><h1>A <span>word</span></h1>")
    "design.gradient-text" "\"word\""
  && quiet "<style>h1{background:linear-gradient(#fff,#eee)}</style><h1>Solid</h1>"
       "design.gradient-text"
  && says
       "<style>.o{width:40px;height:40px;border-radius:50%;filter:blur(24px);background:#0af}</style><div \
        class=o></div><div class=o></div>"
       "design.glow" "2 heavily blurred"
  && quiet
       "<style>.o{width:40px;height:40px;border-radius:50%;filter:blur(23px);background:#0af}</style><div \
        class=o></div><div class=o></div>"
       "design.glow"
  && quiet
       "<style>.o{width:40px;height:40px;filter:blur(24px)}</style><div class=o></div><div \
        class=o></div>"
       "design.glow"
  && says "<style>.g{box-shadow:0 0 30px #22d3ee}</style><p class=g>a<p class=g>b<p class=g>c"
       "design.glow" "glows on 3 elements"
  && quiet "<style>body{text-shadow:0 0 30px #22d3ee}</style><p>a<p>b<p>c" "design.glow"

let%test "glass, stock shadows and side stripes count elements, not rules" =
  says
    "<style>.a{backdrop-filter:blur(1px)}</style><div class=a>1</div><div class=a>2</div><div \
     class=a>3</div>"
    "design.glass" "3 separate elements"
  && quiet "<style>.a{backdrop-filter:blur(1px)}</style><nav class=a>1</nav><div class=a>2</div>"
       "design.glass"
  && says
       "<style>.c{box-shadow:0 0 #0000,0 0 #0000,0 10px 15px -3px rgb(0 0 0/.1),0 4px 6px -4px \
        rgb(0 0 0/.1)}</style><div class=c>1</div><div class=c>2</div><div class=c>3</div>"
       "design.surfaces" "3 boxes"
  && quiet
       "<style>.c{box-shadow:0 2px 0 #222}</style><div class=c>1</div><div class=c>2</div><div \
        class=c>3</div>"
       "design.surfaces"
  && says
       "<style>.s{border-left:4px solid #e11d48;padding:12px}</style><div class=s>1</div><div \
        class=s>2</div>"
       "design.stripes" "2 boxes"
  && quiet
       "<style>blockquote{border-left:4px solid \
        #e11d48;padding:12px}</style><blockquote>1</blockquote><blockquote>2</blockquote>"
       "design.stripes"
  && quiet
       "<style>.s{border:1px solid #ccc;border-left:4px solid #e11d48;padding:12px}</style><div \
        class=s>1</div><div class=s>2</div>"
       "design.stripes"

let%test "eyebrows, stock type and accent words" =
  says
    "<style>.k{text-transform:uppercase;letter-spacing:.2em;font-size:12px}</style><p class=k>Our \
     approach</p><h2>Built for speed</h2>"
    "design.eyebrows" "Eyebrow \"Our approach\""
  && quiet
       "<style>.k{text-transform:uppercase;letter-spacing:.2em;font-size:12px}</style><p \
        class=k>Step 2 of 3</p><h2>Pick a size</h2>"
       "design.eyebrows"
  && quiet "<p>Some ordinary intro text before it</p><h2>Built for speed</h2>" "design.eyebrows"
  && says "<style>body{font-family:Inter,sans-serif}</style><h1>Title here</h1><p>x" "design.type"
       "\"inter\" sets both"
  && quiet
       "<style>body{font-family:Inter,sans-serif} \
        h1{font-family:Georgia,serif}</style><h1>Title</h1>"
       "design.type"
  && says
       "<style>h1 em{font-family:Georgia,serif;font-style:italic} \
        h1{font-family:Arial}</style><h1>Make your work <em>sing</em> today</h1>"
       "design.type" "Accent word \"sing\""

let%test "emoji, hero badge and formula" =
  says "<button>🚀 Launch</button>" "design.emoji" "Emoji 🚀 in <button>"
  && says "<ul><li>✅ Fast</li></ul>" "design.emoji" "list bullet"
  && says "<h2>✨ New</h2>" "design.emoji" "Sparkle"
  && quiet "<p>We loved the trip 🚀 and so did the kids.</p><ul><li>Fast ★</li></ul>" "design.emoji"
  && says
       "<style>.b{border-radius:999px;background:#eee;padding:2px 8px} \
        h1{text-align:center}</style><section><span class=b>New: version 2</span><h1>Ship \
        faster</h1><p>Sub</p><a href=/a>Start</a><a href=/b>Demo</a></section>"
       "design.hero" "Centred hero formula"
  && quiet "<section><h1>Ship faster</h1><p>Sub</p><a href=/a>Start</a></section>" "design.hero"

let%test "icon cards, stat strips and their quiet neighbours [budget 150ms: four styled pages]" =
  let card = "<div class=f><svg viewBox=\"0 0 1 1\"></svg><h3>T</h3><p>x</p></div>" in
  says
    ("<div class=g>" ^ card ^ card ^ card ^ "</div>")
    "design.cards" "3 identical icon-topped cards"
  && quiet
       "<div><div class=f><h3>T</h3><p>x</p></div><div class=f><h3>T</h3><p>y</p></div><div \
        class=f><h3>T</h3><p>z</p></div></div>"
       "design.cards"
  && says
       "<div><div><b>10k+</b><span>users</span></div><div><b>99.9%</b><span>uptime</span></div><div><b>24/7</b><span>support</span></div></div>"
       "design.stats" "3 big round numbers"
  && quiet "<table><tr><td><b>10k+</b>a</td><td><b>99.9%</b>b</td><td><b>50+</b>c</td></tr></table>"
       "design.stats"

let%test "motion, arrows, chrome and mono" =
  let block = "<section data-aos=fade-up>x</section>" in
  says (String.concat "" (List.init 4 (fun _ -> block))) "design.motion" "Scroll-reveal on 4 blocks"
  && quiet (String.concat "" (List.init 3 (fun _ -> block))) "design.motion"
  && says "<a href=/a>A →</a><a href=/b>B →</a><a href=/c>C →</a><a href=/d>D</a>" "design.arrows"
       "3 of 4"
  && quiet "<a href=/a>A</a><a href=/b>B</a><a href=/c>C →</a><a href=/d>D</a>" "design.arrows"
  && says
       "<style>.w span{display:inline-block;width:10px;height:10px;border-radius:50%} .w \
        span:nth-child(1){background:#ff5f57} .w span:nth-child(2){background:#febc2e} .w \
        span:nth-child(3){background:#28c840}</style><div \
        class=w><span></span><span></span><span></span></div>"
       "design.chrome" "Fake window dots"
  && says
       (String.concat "" (List.init 4 (fun _ -> "<p>Berlin · 2026 · Free</p>")))
       "design.chrome" "4 'A · B · C'"
  && says
       ("<style>.m{font-family:\"JetBrains Mono\",monospace}</style>"
       ^ String.concat "" (List.init 8 (fun k -> Printf.sprintf "<p class=m>Label %d</p>" k)))
       "design.mono" "Monospace on 8"
  && quiet
       ("<style>.m{font-family:monospace}</style>"
       ^ String.concat "" (List.init 8 (fun k -> Printf.sprintf "<code class=m>label %d</code>" k))
       )
       "design.mono"

let%test "proof furniture, stock hosts, sections and the kit [budget 150ms: nine pages styled]" =
  says "<p>Trusted by 2,000+ teams</p>" "design.proof" "Generic proof claim"
  && says "<p>Join over 10,000 founders today</p>" "design.proof" "Generic proof claim"
  && says "<img src=\"https://i.pravatar.cc/80\" alt=a>" "design.proof" "pravatar.cc"
  && says
       "<style>.h{background:url(https://images.unsplash.com/photo-1)}</style><div class=h>x</div>"
       "design.proof" "unsplash.com"
  && quiet
       "<p>The Bäckerei Jung in Kassel bakes with it every morning.</p><img src=/team.jpg alt=a>"
       "design.proof"
  && says "<h2>How it works</h2><h2>What our customers say</h2><h2>Pricing</h2><h2>FAQ</h2>"
       "design.sections" "FAQ, how it works, pricing tiers, testimonials"
  && quiet "<h2>How it works</h2><h2>Pricing</h2><h2>The workshop</h2>" "design.sections"
  && says
       "<style>:root{--background:0 0% 100%;--foreground:222.2 84% 4.9%;--primary:222.2 47.4% \
        11.2%;--muted:210 40% 96.1%;--border:214.3 31.8% 91.4%}</style><p>x"
       "design.kit" "4 theme tokens"
  && quiet "<style>:root{--ink:#123;--paper:#fff;--accent:#c40}</style><p>x" "design.kit"

let%test "proof claims and stock headings in the page's language, from its pack" =
  says "<html lang=fr><body><p>Ils nous font confiance</p></body></html>" "design.proof"
    "Generic proof claim"
  && says "<html lang=pl><body><p>Zaufało nam już ponad 10 000 firm</p></body></html>"
       "design.proof" "Generic proof claim"
  && quiet
       "<html lang=fr><body><p>La boulangerie Jung de Kassel l'utilise chaque \
        matin.</p></body></html>"
       "design.proof"
  && quiet "<html lang=en><body><p>Ils nous font confiance</p></body></html>" "design.proof"
  && says
       "<html lang=fr><body><h2>Comment ça marche ?</h2><h2>Témoignages</h2><h2>Nos \
        tarifs</h2><h2>Questions fréquentes</h2></body></html>"
       "design.sections" "FAQ, how it works, pricing tiers, testimonials"
  && says
       "<html lang=pl><body><h2>Jak to działa?</h2><h2>Opinie \
        klientów</h2><h2>Cennik</h2><h2>Zaufali nam</h2></body></html>"
       "design.sections" "how it works, logo strip, pricing tiers, testimonials"
  && quiet
       "<html lang=fr><body><h2>Comment ça marche \
        ?</h2><h2>Tarifs</h2><h2>L'atelier</h2></body></html>"
       "design.sections"

let%test "hero and 'most popular' badges in the page's language, from its pack" =
  says
    "<html lang=de><body><section><span class=badge>Neu: Version 2</span><h1>Brot \
     backen</h1></section></body></html>"
    "design.hero" "Pill badge"
  && quiet
       "<html lang=de><body><section><span class=badge>Kiel, seit 1990</span><h1>Brot \
        backen</h1></section></body></html>"
       "design.hero"
  && says
       "<html lang=fr><body><section><span class=badge>Nouveauté</span><h1>Le \
        pain</h1></section></body></html>"
       "design.hero" "Pill badge"
  &&
  (* A weak signal: it shows where weak signals add up. *)
  let page badge =
    "<html lang=es><body><style>h1{text-align:center} .c{border-radius:12px;background:#f4f4f4} \
     .p{border-radius:999px}</style><section><h1>Pan</h1></section><div><div \
     class=c><h3>A</h3></div><div class=c><h3>B</h3></div><div class=c><h3>C</h3></div></div><a \
     href=/a>A →</a><a href=/b>B →</a><a href=/c>C</a><a href=/d>D</a><a href=/e>E</a><a \
     href=/f>F</a><p data-aos>x</p><h2>Precios</h2><h2>Cómo funciona</h2><p>" ^ badge
    ^ "</p></body></html>"
  in
  says (page "Más popular") "design.defaults" "'most popular' badge"
  && not (says (page "Más popular en Kiel desde 1990") "design.defaults" "'most popular' badge")

let%test "defaults: weak signals add up; reasons are counted; turned-off rules do not count" =
  let weak =
    "<style>h1{text-align:center} .c{border-radius:12px;background:#f4f4f4} \
     .p{border-radius:999px}</style><section><h1>Title</h1></section><div><div \
     class=c><h3>A</h3></div><div class=c><h3>B</h3></div><div class=c><h3>C</h3></div></div><a \
     href=/a>A →</a><a href=/b>B →</a><a href=/c>C</a><a href=/d>D</a><a href=/e>E</a><a \
     href=/f>F</a><p data-aos>x</p><h2>Pricing</h2><h2>FAQ</h2><h2>How it works</h2>"
  in
  says weak "design.defaults" "generator-default signals combine"
  && says weak "design.defaults" "weaker, review in context"
  && quiet "<h1>Title</h1><p>Plain words." "design.defaults"

let%test "pseudo-elements: orbs, glows and arrows drawn without markup count as markup's" =
  says
    "<style>section::before{content:'';display:block;width:40px;height:40px;border-radius:50%;filter:blur(24px);background:#7c3aed}</style><section>a</section><section>b</section>"
    "design.glow" "2 heavily blurred"
  && says
       "<style>p::after{content:'';display:block;width:10px;height:10px;box-shadow:0 0 40px \
        #22d3ee}</style><p>a<p>b<p>c"
       "design.glow" "glows on 3 elements"
  && says
       "<style>a::after{content:' →'}</style><a href=/a>A</a><a href=/b>B</a><a href=/c>C</a><a \
        href=/d>D</a>"
       "design.arrows" "4 of 4"
  && quiet
       "<style>a::after{content:'';display:block;height:1px;background:#333}section::before{content:'§'}</style><a \
        href=/a>A</a><a href=/b>B</a><a href=/c>C</a><a href=/d>D</a><section>x</section>"
       "design.arrows"
  && quiet
       "<style>section::before{content:'§';color:#333}</style><section>a</section><section>b</section>"
       "design.glow"

let%test
    "a monospace face the concept declares is a decision, not a default [budget 300ms: two styled \
     pages]" =
  let labels =
    String.concat "" (List.init 9 (fun k -> Printf.sprintf "<p class=\"m\">Label %d text</p>" k))
  in
  let html =
    "<!doctype html><html lang=\"en\"><head><style>.m{font-family:\"JetBrains \
     Mono\",monospace}</style></head><body><main>" ^ labels ^ "</main></body></html>"
  in
  let run concept =
    let p = Probe.page ~styled:true html in
    let p = { p with concept } in
    List.exists
      (fun (d : Lfm_base.Diagnostic.t) -> Lfm_base.Rule_id.to_string d.rule = "design.mono")
      (Engine.run (Engine.plan checks) p)
  in
  run None
  && not
       (run
          (Some
             {
               Page.colors = [];
               families = [ "JetBrains Mono, monospace" ];
               imagery = 0;
               images = [];
               use = [];
               avoid = [];
               spine = [];
             }))

let%test "a heading that reads as a badge or a 'most popular' label is no section, and no crash" =
  quiet "<html lang=de><body><h2>Neu im Team?</h2></body></html>" "design.sections"
  && quiet "<html lang=en><body><h2>New on the team?</h2><h3>Most popular</h3></body></html>"
       "design.sections"

let%test
    "decorative 01, 02, 03: in text, in counters; a list to 10, dates, steps and tables are none" =
  let row l =
    String.concat "" (List.map (fun t -> "<div><span>" ^ t ^ "</span><p>x</p></div>") l)
  in
  says (row [ "01"; "02"; "03" ]) "design.numbering" "3 labels count up"
  && says "<h3>01 / Plan</h3><h3>02 / Bake</h3><h3>03 / Eat</h3><h3>04 / Rest</h3>"
       "design.numbering" "4 labels"
  && says
       "<style>li{counter-increment:s}li::before{content:counter(s,decimal-leading-zero)}</style><ol><li>a<li>b<li>c</ol>"
       "design.numbering" "3 labels"
  && quiet (row [ "01"; "02" ]) "design.numbering"
  && quiet (row [ "01"; "02"; "03"; "04"; "05"; "06"; "07"; "08"; "09"; "10" ]) "design.numbering"
  && quiet (row [ "1"; "2"; "3" ]) "design.numbering"
  && quiet (row [ "01.02.2026"; "02:30"; "03 44 55" ]) "design.numbering"
  && quiet "<table><tr><td>01<td>02<td>03</table>" "design.numbering"
  && quiet
       ("<section data-reason=\"R3: plate numbers\">" ^ row [ "01"; "02"; "03" ] ^ "</section>")
       "design.numbering"

let%test "hard offset shadows and striped fills count towards the defaults, never alone" =
  let page css =
    "<style>" ^ css ^ "</style>"
    ^ "<div class=s>x</div><h3>01</h3><h3>02</h3><h3>03</h3><a href=/a>A →</a><a href=/b>B →</a><a \
       href=/c>C</a><a href=/d>D</a><a href=/e>E</a><a href=/f>F</a><p data-aos>x</p>"
  in
  says
    (page
       ".s{box-shadow:8px 8px 0 #111;background:repeating-linear-gradient(45deg,#fff 0 4px,#eee \
        4px 8px)}")
    "design.defaults" "hard offset shadow"
  && says
       (page
          ".s{box-shadow:8px 8px 0 \
           #111}.s::before{content:'';display:block;height:9px;background:repeating-linear-gradient(45deg,#fff \
           0 4px,#eee 4px 8px)}")
       "design.defaults" "repeating stripes"
  && (not (says (page ".s{box-shadow:0 1px 0 #111}") "design.defaults" "hard offset shadow"))
  && quiet "<style>.s{box-shadow:8px 8px 0 #111}</style><div class=s>x</div>" "design.surfaces"
