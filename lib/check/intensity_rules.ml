(* Intensity (section 14): what each content section of the built page brings, measured at the phone
   and the desktop as its scripts leave it, against the contract of the page's level. Media from the
   boxes that show; motion from the style model's animations and what the script tier saw move;
   interaction from what one input to each listening element changed; typography, composition,
   colour and detail from computed styles and boxes. And what holds at every level: movement a
   visitor can pause, loops that say what they show. *)
open Lfm_base

let define id summary help = Rule.define id ~severity:Severity.Error summary ~help

let section_rule =
  define "intensity.section" "Each content section brings what the page's intensity asks of it."
    "Errors when a content section lacks a register its level requires: at balanced, two beyond \
     text (media, motion, interaction, display type, its own composition, colour or depth, \
     detail); at immersive, media over a fifth of it, a moment of motion and something that \
     responds to input, and three of the other four. A moment or interaction the concept's Spine \
     plans for the section and the page does not have is named too. The level is the promise of \
     the page (lfm.json \"intensity\"): build what the section plans, or lower the level for a \
     reason the concept cites."

let page_rule =
  define "intensity.page" "The page's motion, interaction, media and layout match its intensity."
    "Errors at balanced when fewer than half the content sections hold media, when the page has \
     fewer than two or more than four moments of motion, when nothing beyond a form responds to \
     input, or when three sections in a row share a layout; at immersive when two in a row share \
     one. Counted from the built page at the phone and the desktop. Give the sections their own \
     layouts and the moments and interactions the concept plans, or set the level the page is."

let first_screen_rule =
  define "intensity.first-screen" "The first screen holds the media its intensity asks for."
    "Errors when the first screen at the phone or the desktop shows less media than the level \
     asks: 30 % of the screen at balanced, half the screen at immersive, where it must also move \
     or respond. The first screen decides whether a visitor stays; lfm measures what shows there, \
     icons excluded. Show the product, the place or the work at the size the level promises."

let ceiling_rule =
  define "intensity.ceiling" "A restrained page stays lean: one moment of motion at most."
    "Errors when a restrained page runs more than one moment of motion: animations on load, what \
     moves as the visitor scrolls, script animations, autoplaying video. Restrained is a promise \
     of calm and speed, and motion beyond one orchestrated moment breaks it. Keep the moment the \
     concept names and feedback on input, or raise the intensity in lfm.json for a reason the \
     concept cites."

let pause_rule =
  define "ux.pause" "Movement that lasts longer than five seconds can be paused."
    "Errors for an animation that runs longer than five seconds (or forever) on a box of 48 px or \
     more, and for a looping autoplay video without controls, when the page has no control that \
     pauses it. Moving content that cannot be stopped distracts visitors with attention disorders \
     and stops screen magnifier users from reading (WCAG 2.2.2). Stop the motion within five \
     seconds, or add a visible pause button, or give the video controls."

let captions_rule =
  Rule.define "ux.captions" ~severity:Severity.Warning
    "A looping video that shows something says what it shows."
    ~help:
      "Warns for an autoplaying looping video with no caption or subtitle track, no figure caption \
       and no aria-describedby, that is not marked decorative with aria-hidden=\"true\". Visitors \
       who cannot see it, or whose device does not play it, lose what it shows. Mark a decorative \
       loop aria-hidden=\"true\"; caption an informative one, or say in text next to it what it \
       shows."

let rules = [ section_rule; page_rule; first_screen_rule; ceiling_rule; pause_rule; captions_rule ]

open Shape

(* ── The contract ── *)

let pct f = Printf.sprintf "%.0f %%" (100. *. f)

let heading (s : Sections.section) k =
  if String.trim s.heading = "" then Printf.sprintf "Section %d" (k + 1)
  else Printf.sprintf "\"%s\"" (Text.squash s.heading)

let plan_misses (p : Page.plan option) r =
  match p with
  | None -> []
  | Some p ->
      let planned v =
        let v = String.lowercase_ascii (String.trim v) in
        v <> "" && v <> "none"
      in
      List.filter_map Fun.id
        [
          (if planned p.moment && r.moments = [] then Some ("the moment it plans (" ^ p.moment ^ ")")
           else None);
          (if planned p.interaction && r.interactions = [] then
             Some ("the interaction it plans (" ^ p.interaction ^ ")")
           else None);
          (if planned p.media && r.media <= 0. then Some ("the media it plans (" ^ p.media ^ ")")
           else None);
        ]

let check_page c =
  match (Ctx.page c).intensity with
  | None -> ()
  | Some level ->
      let secs : Sections.t = Ctx.Fact.get c Sections.fact in
      let regs = measure c secs in
      let count = Array.length regs in
      let lvl = Intensity.to_string level in
      let plans =
        match (Ctx.page c).concept with Some k -> Array.of_list k.spine | None -> [||]
      in
      let plan k = if Array.length plans = count && k < count then Some plans.(k) else None in
      let same_shape a b = a.skeleton = b.skeleton in
      let own_layout k =
        (k = 0 || not (same_shape regs.(k) regs.(k - 1)))
        && (k = count - 1 || not (same_shape regs.(k) regs.(k + 1)))
      in
      let colour k =
        regs.(k).depth
        || (k > 0 && regs.(k).ground <> regs.(k - 1).ground)
        || (k < count - 1 && regs.(k).ground <> regs.(k + 1).ground)
      in
      (* The registers a section brings beyond text, by name. *)
      let beyond_text k =
        let r = regs.(k) in
        List.filter_map
          (fun (has, name) -> if has then Some name else None)
          [
            (r.media > 0., "media");
            (r.moments <> [], "motion");
            (r.interactions <> [], "interaction");
            (r.typography, "display type");
            (own_layout k, "a layout of its own");
            (colour k, "its own colour or depth");
            (r.detail, "detail");
          ]
      in
      let report_section k missing =
        let misses = plan_misses (plan k) regs.(k) in
        let all = missing @ misses in
        if all <> [] then
          Ctx.report c section_rule ~el:secs.list.(k).el
            (Printf.sprintf "%s lacks %s (%s: %s)."
               (heading secs.list.(k) k)
               (String.concat ", " all) lvl
               (match level with
               | Immersive ->
                   "every section has media, motion and interaction, and three of the rest"
               | Balanced -> "every section brings two registers beyond text"
               | Restrained -> "lean"))
            ~fix:
              "Build what the concept plans for this section: media that shows the subject, a \
               moment that moves on load or as the visitor scrolls, something that changes the \
               section when used (a selector, a toggle, a calculator; a link that only leads \
               elsewhere does not count). Or lower the page's intensity in lfm.json for a reason \
               the concept cites."
      in
      (match level with
      | Restrained -> Array.iteri (fun k _ -> report_section k []) regs
      | Balanced ->
          Array.iteri
            (fun k _ ->
              match beyond_text k with
              | [] -> report_section k [ "two registers beyond text (it has none)" ]
              | [ one ] ->
                  report_section k
                    [ Printf.sprintf "a second register beyond text (it has %s)" one ]
              | _ -> report_section k [])
            regs
      | Immersive ->
          Array.iteri
            (fun k r ->
              let rest =
                List.length (List.filter Fun.id [ r.typography; own_layout k; colour k; r.detail ])
              in
              report_section k
                (List.filter_map Fun.id
                   [
                     (if r.media < 0.2 then
                        Some (Printf.sprintf "media (%s of it, 20 %% asked)" (pct r.media))
                      else None);
                     (if r.moments = [] then Some "motion" else None);
                     (if r.interactions = [] then Some "interaction" else None);
                     (if rest < 3 then
                        Some
                          (Printf.sprintf
                             "three of typography, composition, colour, detail (it has %d)" rest)
                      else None);
                   ]))
            regs);
      (* The page's counts. *)
      let moments = List.concat_map (fun r -> r.moments) (Array.to_list regs) in
      let interactions = List.concat_map (fun r -> r.interactions) (Array.to_list regs) in
      (* The first run of [n] sections in a row with one layout, named by their headings. *)
      let run_of n =
        let rec go k cur =
          if k >= count then None
          else
            let cur = if k > 0 && same_shape regs.(k) regs.(k - 1) then cur + 1 else 1 in
            if cur >= n then
              Some
                (String.concat ", "
                   (List.init n (fun j -> heading secs.list.(k - n + 1 + j) (k - n + 1 + j))))
            else go (k + 1) cur
        in
        go 0 0
      in
      let page_issue what =
        Ctx.report c page_rule
          (Printf.sprintf "The page %s (%s)." what lvl)
          ~fix:
            "Give the sections the media, moments and interactions the concept plans and layouts \
             of their own, or set the intensity the page is in lfm.json."
      in
      (match level with
      | Restrained ->
          if List.length moments > 1 then
            Ctx.report c ceiling_rule
              (Printf.sprintf "A restrained page runs %d moments of motion: %s."
                 (List.length moments) (String.concat ", " moments))
              ~fix:
                "Keep the one moment the concept names and feedback on input; or raise the \
                 intensity in lfm.json for a reason the concept cites."
      | Balanced ->
          let with_media = Array.fold_left (fun n r -> if r.media > 0. then n + 1 else n) 0 regs in
          if count > 0 && 2 * with_media < count then
            page_issue
              (Printf.sprintf "has media in %d of %d sections; half is asked" with_media count);
          let m = List.length moments in
          if m < 2 || m > 4 then
            page_issue (Printf.sprintf "runs %d moments of motion; 2 to 4 are asked" m);
          if interactions = [] then page_issue "has nothing beyond a form that responds to input";
          Option.iter
            (fun names -> page_issue ("lays out three sections in a row alike: " ^ names))
            (run_of 3)
      | Immersive ->
          Option.iter
            (fun names -> page_issue ("lays out two sections in a row alike: " ^ names))
            (run_of 2));
      (* The first screen. *)
      (* Restrained has no floor: a lean page of text is restrained too. *)
      let need, moves =
        match level with
        | Restrained -> (0., false)
        | Balanced -> (0.3, false)
        | Immersive -> (0.5, true)
      in
      List.iter
        (fun (v, what) ->
          let got = first_screen c v in
          if need > 0. && got < need then
            Ctx.report c first_screen_rule
              (Printf.sprintf "Media covers %s of the first screen at the %s; %s asks for %s."
                 (pct got) what lvl (pct need))
              ~fix:
                "Show the product, the place or the work in the first screen at the size the level \
                 promises, sized so it does not shift.")
        [ (phone, "phone"); (desktop, "desktop") ];
      if moves && not (first_moves c) then
        Ctx.report c first_screen_rule
          "Nothing in the first screen moves or responds to input (immersive)."
          ~fix:"Give the first screen its moment: media that moves, or a scene that responds."

let pause_words =
  [ "pause"; "stop"; "anhalten"; "pausieren"; "arr\xc3\xaater"; "pausa"; "detener"; "parar";
    "fermare"; "pauze"; "stoppen"; "zatrzymaj"; "wstrzymaj" ]
[@@ocamlformat "disable"]

let check_pause c =
  let d = Ctx.dom c in
  let n = Dom.length d in
  let control =
    List.exists
      (fun i ->
        (Dom.name d i = "button" || Dom.attr d i "role" = Some "button")
        &&
        let t =
          String.lowercase_ascii
            (Dom.text d i ^ " "
            ^ Option.value ~default:"" (Dom.attr d i "aria-label")
            ^ " "
            ^ Option.value ~default:"" (Dom.attr d i "title"))
        in
        List.exists (fun w -> Utf8.has_word t w) pause_words)
      (List.init n Fun.id)
  in
  if not control then begin
    let reported = ref false in
    for i = 0 to n - 1 do
      if (not !reported) && Styles.rendered c phone i then begin
        let _, _, w, h = Styles.box c phone i in
        (if Float.min w h >= 48. then
           match List.find_opt (fun (_, total) -> total > 5000.) (animations c phone i) with
           | Some (a, total) ->
               reported := true;
               Ctx.report c pause_rule ~el:i
                 (Printf.sprintf "The animation %s runs %s and nothing pauses it." a
                    (if total = infinity then "forever" else Printf.sprintf "%.0f s" (total /. 1000.)))
                 ~fix:
                   "End it within five seconds, or add a visible button that pauses it (and honour \
                    reduced motion)."
           | None -> ());
        if
          (not !reported)
          && Dom.name d i = "video"
          && Dom.has d i "autoplay" && Dom.has d i "loop"
          && not (Dom.has d i "controls")
        then begin
          reported := true;
          Ctx.report c pause_rule ~el:i
            "A looping autoplay video has no controls and nothing pauses it."
            ~fix:"Add controls, or a visible button that pauses the video."
        end
      end
    done
  end

let check_captions c =
  let d = Ctx.dom c in
  for i = 0 to Dom.length d - 1 do
    if
      Dom.name d i = "video"
      && Dom.has d i "autoplay" && Dom.has d i "loop"
      && (not (Dom.aria_hidden d i))
      && (not (Dom.has d i "aria-describedby"))
      && Styles.rendered c phone i
    then begin
      let track = ref false in
      for j = i + 1 to Dom.last d i do
        if
          Dom.name d j = "track"
          && List.mem
               (String.lowercase_ascii (Option.value ~default:"subtitles" (Dom.attr d j "kind")))
               [ "captions"; "subtitles"; "descriptions" ]
        then track := true
      done;
      let p = Dom.parent d i in
      let figcaption =
        p >= 0
        && Dom.name d p = "figure"
        &&
        let f = ref false in
        for j = p + 1 to Dom.last d p do
          if Dom.name d j = "figcaption" && String.trim (Dom.text d j) <> "" then f := true
        done;
        !f
      in
      if not (!track || figcaption) then
        Ctx.report c captions_rule ~el:i
          "A looping video plays with no caption, track or description of what it shows."
          ~fix:
            "Mark a decorative loop aria-hidden=\"true\"; caption an informative one with a \
             figcaption or a captions track."
    end
  done

let checks =
  [
    Check.page "intensity" ~media:(Check.Screen "intensity is what a screen shows and how it moves")
      [ section_rule; page_rule; first_screen_rule; ceiling_rule ] (fun c ->
        if Styles.available c then check_page c);
    Check.page "ux.pause" ~media:(Check.Screen "nothing on paper moves") [ pause_rule ] (fun c ->
        if Styles.available c then check_pause c);
    Check.page "ux.captions" ~media:(Check.Screen "nothing on paper plays") [ captions_rule ]
      (fun c -> if Styles.available c then check_captions c);
  ]

(* ── Tests: through the real parser, style engine and script tier ── *)

let%fixture found ?(spine = []) level s =
  let p = Probe.page ~styled:true s in
  let concept =
    if spine = [] then None
    else
      Some
        { Page.colors = []; families = []; imagery = 0; images = []; use = []; avoid = []; spine }
  in
  Engine.run (Engine.plan checks) { p with intensity = Some level; concept }
  |> List.map (fun (f : Diagnostic.t) -> (Rule_id.to_string f.rule, f.message))

let%fixture says ?spine level s rule part =
  List.exists (fun (r, m) -> r = rule && Text.contains m part) (found ?spine level s)

let%fixture quiet ?spine level s rule =
  not (List.exists (fun (r, _) -> r = rule) (found ?spine level s))

let%fixture hero =
  {|<img src=a.jpg alt="The kayak at the jetty" width=1600 height=900 style="width:100%;height:auto;display:block">|}

let%fixture fade =
  "<style>@keyframes in{from{opacity:0}to{opacity:1}} .m{animation:in .6s} \
   .m{width:200px;height:100px}</style>"

let%test
    "restrained: one moment is lean, two break the ceiling; a page of text alone is lean too \
     [budget 200ms: four pages styled]" =
  let one =
    fade ^ "<main><section>" ^ hero ^ "<h1>Kayaks</h1><div class=m>x</div></section></main>"
  in
  let two =
    fade ^ "<main><section>" ^ hero
    ^ "<h1>Kayaks</h1><div class=m>x</div></section><section><h2>B</h2><div \
       class=m>y</div></section></main>"
  in
  quiet Restrained one "intensity.ceiling"
  && says Restrained two "intensity.ceiling" "runs 2 moments of motion"
  && quiet Restrained "<main><section><h1>Kayaks</h1><p>Text.</p></section></main>"
       "intensity.first-screen"
  && quiet Restrained two "intensity.section"

let%test
    "balanced: a section of text alone lacks two registers; the page's moments are counted [budget \
     200ms: two pages styled]" =
  let page =
    "<main><section>" ^ hero
    ^ "<h1>Kayaks</h1></section><section><h2>Prices</h2><p>From 20 euros an \
       hour.</p></section></main>"
  in
  says Balanced page "intensity.section" "\"Prices\" lacks a second register beyond text (it has"
  && says Balanced page "intensity.page" "runs 0 moments of motion; 2 to 4 are asked"
  && says Balanced page "intensity.page" "nothing beyond a form that responds"

let%test
    "immersive: media, motion and interaction in every section, half the first screen [budget \
     300ms: two pages styled, one with scripts given input]" =
  let section extra =
    "<section><h2>Routes</h2><p>Three routes round the lake.</p>" ^ extra ^ "</section>"
  in
  let still = "<main>" ^ section "" ^ "</main>" in
  let lively =
    fade ^ "<main>"
    ^ section
        "<div class=m>x</div><button id=b>Show the long route</button><p id=o>Short \
         route.</p><script>document.getElementById('b').addEventListener('click',()=>{document.getElementById('o').textContent='The \
         long route: 14 km.'})</script>"
    ^ "</main>"
  in
  says Immersive still "intensity.section"
    "lacks media (0 % of it, 20 % asked), motion, interaction"
  && says Immersive still "intensity.first-screen" "Media covers 0 % of the first screen"
  && says Immersive lively "intensity.section" "lacks media (0 % of it, 20 % asked), three of"

let%test
    "what moves as the visitor scrolls is a moment: a class an observer adds [budget 300ms: a page \
     walked with its scripts]" =
  let page =
    "<style>.r{transition:transform \
     .4s;transform:translateY(40px);height:120px}.r.on{transform:none}</style><main><section><h2>A</h2><p>a</p></section><section \
     style='margin-top:1200px'><h2>B</h2><div class=r>Reveal</div></section></main><script>const \
     o=new \
     IntersectionObserver(es=>es.forEach(e=>{if(e.isIntersecting)e.target.classList.add('on')}));document.querySelectorAll('.r').forEach(e=>o.observe(e))</script>"
  in
  let page = Text.replace_all page ~sub:"<p>a</p>" ~by:"<p>a</p><div class=m>x</div>" in
  says Restrained (fade ^ page) "intensity.ceiling" "what moves as the visitor scrolls"

let%test "a Spine plan the page does not keep is named [budget 100ms: one page styled]" =
  let page = "<main><section>" ^ hero ^ "<h1>Kayaks</h1></section></main>" in
  says
    ~spine:[ { Page.media = "the jetty photo"; moment = "none"; interaction = "the route picker" } ]
    Balanced page "intensity.section" "the interaction it plans (the route picker)"

let%test
    "ux.pause: endless motion needs a pause control; video loops need controls [budget 200ms: four \
     pages styled]" =
  let spin =
    "<style>@keyframes s{to{transform:rotate(1turn)}} .w{width:200px;height:200px;animation:s 3s \
     infinite}</style><div class=w>o</div>"
  in
  says Restrained spin "ux.pause" "runs forever and nothing pauses it"
  && quiet Restrained (spin ^ "<button>Pause</button>") "ux.pause"
  && says Restrained "<video src=v.mp4 autoplay loop muted width=400 height=300></video>" "ux.pause"
       "no controls"
  && quiet Restrained "<video src=v.mp4 autoplay loop muted controls width=400 height=300></video>"
       "ux.pause"

let%test
    "ux.captions: an informative loop says what it shows; a decorative one is hidden [budget \
     150ms: three pages styled]" =
  let v a =
    "<video src=v.mp4 autoplay loop muted controls width=400 height=300" ^ a ^ "></video>"
  in
  says Restrained (v "") "ux.captions" "no caption"
  && quiet Restrained (v " aria-hidden=true") "ux.captions"
  && quiet Restrained
       ("<figure>" ^ v "" ^ "<figcaption>The lake at dawn.</figcaption></figure>")
       "ux.captions"

let%test "a page lfm does not build is not judged for intensity [budget 100ms: one page styled]" =
  let p = Probe.page ~styled:true "<main><section><h1>T</h1></section></main>" in
  not
    (List.exists
       (fun (f : Diagnostic.t) ->
         String.starts_with ~prefix:"intensity." (Rule_id.to_string f.rule))
       (Engine.run (Engine.plan checks) p))
