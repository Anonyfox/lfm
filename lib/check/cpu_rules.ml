(* What a page makes the device do all the time (6.5): animations that lay the page out on every
   frame, transitions of every property, layers will-change keeps, and what scripts keep running:
   listeners that hold scrolling up or force layouts, frame loops, fast timers, video playing off
   the screen. The CSS from the style model; the scripts measured as lfm's engine runs them. *)
open Lfm_base
module S = Lfm_native.Style

let how_run =
  "lfm runs the page's scripts at phone size (390×844) through load and two seconds of virtual \
   time, then scrolls through the page a screen at a time, giving each position a second."

let layout_animation =
  Rule.define "perf.layout-animation" ~severity:Severity.Warning
    "Animations and transitions change transform and opacity, not layout."
    ~help:
      "Warns when an element runs a keyframe animation or a transition that changes a size, a \
       position, spacing, a border width or a text metric (width, height, top, margin, padding, \
       font-size and the like). The browser lays the page out again on every frame of it, on the \
       main thread: animations stutter on phones and keep the processor busy. transform and \
       opacity move, scale and fade without layout. Animate transform (translate, scale) and \
       opacity instead. Shapes inside an SVG drawing are left out: they repaint the drawing, not \
       the page's layout."

let transition_all =
  Rule.define "perf.transition-all" ~severity:Severity.Warning
    "Transitions name the properties they animate."
    ~help:
      "Warns when an element transitions all properties (transition: all, or a transition without \
       a property). Every property that changes then animates, layout ones included, and a hover \
       or class change can start dozens of animations no design asked for. Name the properties, \
       such as transition: transform 200ms, opacity 200ms."

let will_change =
  Rule.define "perf.will-change" ~severity:Severity.Warning
    "will-change is kept for a few elements about to animate."
    ~help:
      "Warns when will-change is set on the root or the body, or when the elements that carry it \
       cover more than three phone screens together. Each such element is kept in a layer of its \
       own, its pixels held in graphics memory for as long as the rule applies: on phones that \
       memory runs out, and the page slows down instead of speeding up. Set will-change only on an \
       element about to animate, or leave it out: transform and opacity animations get their layer \
       anyway."

let passive_listener =
  Rule.define "perf.passive-listener" ~severity:Severity.Warning
    "Touch and wheel listeners let the page scroll without waiting for them."
    ~help:
      "Warns when a script adds a touchstart, touchmove, wheel or mousewheel listener that is not \
       passive (passive: false, or no passive on an element other than the window, the document \
       and the body) and that never calls preventDefault. The browser must run such a listener \
       before every scroll it starts, in case it cancels it: scrolling waits for the script. \
       Lighthouse judges listeners by the same test of their source. Add { passive: true }."

let scroll_layout =
  Rule.define "perf.scroll-layout" ~severity:Severity.Warning
    "Scroll listeners do not force a layout."
    ~help:
      ("Warns when a scroll listener changes the page and then reads its geometry \
        (getBoundingClientRect, offsetTop, scrollHeight and the like) in the same event, so the \
        browser lays the page out again on every scroll event, which fire many times a second. "
     ^ how_run
     ^ " Use an IntersectionObserver for what comes into view, or read the geometry first and \
        write in a requestAnimationFrame.")

let frame_loop =
  Rule.define "perf.frame-loop" ~severity:Severity.Warning
    "Animation frame loops stop when their work is done."
    ~help:
      ("Warns when a script still asks for an animation frame on every frame after load and a \
        scroll through the page. " ^ how_run
     ^ " A loop that never stops runs sixty times a second while the page is open, on screen or \
        not: it drains the battery and warms the phone. Stop the loop when the animation ends or \
        its element leaves the screen (an IntersectionObserver), and do not start it with reduced \
        motion asked for; for steady motion use CSS animations of transform and opacity.")

let interval =
  Rule.define "perf.interval" ~severity:Severity.Warning
    "Repeating timers run at most ten times a second."
    ~help:
      ("Warns when a timer repeating more often than every 100 ms is still running after load and \
        a scroll through the page. " ^ how_run
     ^ " Such a timer wakes the processor all the time, whether or not anything changes. Animate \
        with CSS or requestAnimationFrame, which pause off screen, and clear the timer when its \
        work is done.")

let offscreen_video =
  Rule.define "perf.offscreen-video" ~severity:Severity.Warning
    "Video a script plays pauses when it leaves the screen."
    ~help:
      ("Warns when a script plays a video that keeps playing while it is entirely off the screen. "
     ^ how_run
     ^ " A playing video decodes frames on every refresh, seen or not. Pause it when it leaves the \
        screen and play it when it comes back, with an IntersectionObserver.")

let rules =
  [
    layout_animation;
    transition_all;
    will_change;
    passive_listener;
    scroll_layout;
    frame_loop;
    interval;
    offscreen_video;
  ]

(* ── The CSS ── *)

let names s =
  List.filter (fun n -> n <> "" && n <> "none") (List.map String.trim (String.split_on_char ',' s))

let list s = List.map String.trim (String.split_on_char ',' s)

(* A computed time: "0.5s", "200ms". *)
let ms s =
  let s = String.trim s in
  let num t f = Option.map f (float_of_string_opt t) in
  if String.ends_with ~suffix:"ms" s then num (String.sub s 0 (String.length s - 2)) Fun.id
  else if String.ends_with ~suffix:"s" s then
    num (String.sub s 0 (String.length s - 1)) (fun x -> x *. 1000.)
  else None

(* The [k]-th of a computed list, repeating as CSS repeats lists. *)
let nth l k = match l with [] -> None | l -> Some (List.nth l (k mod List.length l))

(* The screens without reduced motion, in light (dark styles the same boxes). *)
let screens = List.filter (fun v -> not (Styles.dark v)) Styles.all

(* Each transition of the element that runs: its property and duration in milliseconds. *)
let transitions c v i =
  let props = list (Styles.get c v i Styles.Transition_property) in
  let times = list (Styles.get c v i Styles.Transition_duration) in
  List.filter_map
    (fun (k, p) ->
      match Option.bind (nth times k) ms with Some t when t > 0. -> Some (p, t) | _ -> None)
    (List.mapi (fun k p -> (k, p)) props)

(* What lays the element out on every frame in a variant, if anything. Shapes inside an SVG drawing
   are not in the page's layout: their sizes and positions only repaint the drawing. *)
let relayout c v i =
  let d = Ctx.dom c in
  let p = Dom.parent d i in
  if Dom.foreign d i && p >= 0 && Dom.foreign d p then None
  else
    let anim =
      List.find_map
        (fun n ->
          match Styles.animation c n with
          | Some { relayout = Some p; _ } -> Some (Printf.sprintf "the animation %s changes %s" n p)
          | _ -> None)
        (names (Styles.get c v i Styles.Animation_name))
    in
    match anim with
    | Some _ -> anim
    | None ->
        List.find_map
          (fun (p, t) ->
            if List.mem p S.relayout then Some (Printf.sprintf "a %g ms %s transition" t p)
            else None)
          (transitions c v i)

(* Each element's first finding across the screens, in document order. *)
let per_element c judge =
  let d = Ctx.dom c in
  List.filter_map
    (fun i ->
      if Dom.in_template d i then None
      else
        List.find_map
          (fun v ->
            if Styles.rendered c v i then Option.map (fun w -> (i, w)) (judge v i) else None)
          screens)
    (List.init (Dom.length d) Fun.id)

(* One finding for a page: the first three, and how many more. *)
let report_all c rule ~intro ~fix = function
  | [] -> ()
  | (first, _) :: _ as all ->
      let d = Ctx.dom c in
      let shown = List.filteri (fun k _ -> k < 3) all in
      let more = List.length all - List.length shown in
      Ctx.report c rule ~el:first
        (Printf.sprintf "%s: %s%s." intro
           (String.concat "; "
              (List.map (fun (i, what) -> Printf.sprintf "%s on %s" what (Dom.label d i)) shown))
           (if more > 0 then Printf.sprintf "; %d more" more else ""))
        ~fix

let css_check =
  Check.page "perf.css-demand"
    ~media:(Check.Screen "downloads, weight and motion are a screen's: a PDF embeds what it prints")
    [ layout_animation; transition_all; will_change ] (fun c ->
      if Styles.available c then begin
        let d = Ctx.dom c in
        report_all c layout_animation
          (per_element c (relayout c))
          ~intro:"Animations lay the page out again on every frame"
          ~fix:
            "Animate transform (translate, scale) and opacity instead of sizes, positions and \
             spacing.";
        report_all c transition_all
          (per_element c (fun v i ->
               List.find_map
                 (fun (p, t) ->
                   if p = "all" then Some (Printf.sprintf "transition: all %g ms" t) else None)
                 (transitions c v i)))
          ~intro:"Transitions animate every property that changes"
          ~fix:"Name the properties: transition: transform 200ms, opacity 200ms.";
        (* The layers will-change keeps on the phone. *)
        let v = Styles.phone in
        let layered =
          List.filter
            (fun i ->
              (not (Dom.in_template d i))
              && Styles.rendered c v i
              &&
              match String.trim (Styles.get c v i Styles.Will_change) with
              | "" | "auto" -> false
              | _ -> true)
            (List.init (Dom.length d) Fun.id)
        in
        let w, h = Styles.size v in
        let screen = float_of_int (w * h) in
        let area =
          List.fold_left
            (fun a i ->
              let _, _, bw, bh = Styles.box c v i in
              a +. (Float.max 0. bw *. Float.max 0. bh))
            0. layered
        in
        match List.find_opt (fun i -> List.mem (Dom.name d i) [ "html"; "body" ]) layered with
        | Some i ->
            Ctx.report c will_change ~el:i
              (Printf.sprintf "will-change: %s on %s keeps the whole page in a layer of its own."
                 (Styles.get c v i Styles.Will_change)
                 (Dom.label d i))
              ~fix:"Remove it from the root and the body; set it only on what is about to animate."
        | None ->
            if area > 3. *. screen then
              Ctx.report c will_change ~el:(List.hd layered)
                (Printf.sprintf
                   "will-change keeps %d elements in layers of their own, %.1f phone screens of \
                    pixels together (%s first)."
                   (List.length layered) (area /. screen)
                   (Dom.label d (List.hd layered)))
                ~fix:
                  "Set will-change only on an element about to animate, or leave it out; transform \
                   and opacity animations get their layer anyway."
      end)

(* ── The scripts ── *)

(* How a finding names a script's element: its file, or the inline script. *)
let script_name d el =
  if el < 0 || el >= Dom.length d then "a script"
  else if Dom.name d el <> "script" then Dom.label d el
  else
    match Dom.attr d el "src" with
    | Some src when String.trim src <> "" -> String.trim src
    | _ -> "an inline script"

let script_check =
  Check.page "perf.script-demand" ~media:(Check.Screen "a printable has no scripts")
    [ passive_listener; scroll_layout; frame_loop; interval; offscreen_video ] (fun c ->
      match Styles.script c with
      | None -> ()
      | Some s ->
          let d = Ctx.dom c in
          let el (p : S.problem) = if p.el >= 0 && p.el < Dom.length d then Some p.el else None in
          List.iter
            (fun (p : S.problem) ->
              match p.kind with
              | S.Blocking_listener ->
                  Ctx.report c passive_listener ?el:(el p)
                    (Printf.sprintf
                       "A %s listener on %s holds up scrolling: it is not passive and never calls \
                        preventDefault."
                       p.message
                       (if p.el >= 0 && p.el < Dom.length d && Dom.name d p.el <> "script" then
                          Dom.label d p.el
                        else "the page"))
                    ~fix:"Add { passive: true } as the listener's third argument."
              | S.Scroll_layout ->
                  Ctx.report c scroll_layout ?el:(el p)
                    (Printf.sprintf
                       "A scroll listener in %s changes the page and reads its layout in the same \
                        event, forcing a layout on every scroll."
                       (script_name d p.el))
                    ~fix:
                      "Use an IntersectionObserver for what comes into view, or read the geometry \
                       first and write in a requestAnimationFrame."
              | S.Frame_loop ->
                  Ctx.report c frame_loop ?el:(el p)
                    (Printf.sprintf
                       "A requestAnimationFrame loop in %s still runs on every frame after load \
                        and a scroll through the page (%s ms of script per frame on a phone)."
                       (script_name d p.el) p.message)
                    ~fix:
                      "Stop the loop when its animation ends or its element leaves the screen, and \
                       skip it with reduced motion asked for."
              | S.Fast_timer ->
                  Ctx.report c interval ?el:(el p)
                    (Printf.sprintf
                       "A timer in %s still repeats every %s ms after load and a scroll through \
                        the page."
                       (script_name d p.el) p.message)
                    ~fix:
                      "Animate with CSS or requestAnimationFrame, and clear the timer when its \
                       work is done."
              | S.Offscreen_video ->
                  Ctx.report c offscreen_video ?el:(el p)
                    (Printf.sprintf "A script keeps %s playing while it is off the screen."
                       (match el p with Some i -> Dom.label d i | None -> "a video"))
                    ~fix:
                      "Pause it when it leaves the screen and play it when it comes back, with an \
                       IntersectionObserver."
              | S.Uncaught | S.Console | S.Not_found | S.Unverified -> ())
            s.problems)

let checks = [ css_check; script_check ]

(* ── Tests: through the real parser, style engine and script engine ── *)

let%fixture says s rule part = Probe.says ~styled:true checks s rule part
let%fixture quiet s rule = Probe.quiet ~styled:true checks s rule

let%test "layout animations: keyframes and transitions of sizes and spacing, not transform" =
  says
    "<style>@keyframes grow{from{width:10px}to{width:200px}} .bar{animation:grow 1s \
     infinite}</style><div class=bar>x</div>"
    "perf.layout-animation" "the animation grow changes width on <div.bar>"
  && says "<style>.p{transition:height .3s}</style><div class=p>x</div>" "perf.layout-animation"
       "a 300 ms height transition on <div.p>"
  && says "<style>.m{transition:margin .2s}</style><div class=m>x</div>" "perf.layout-animation"
       "a 200 ms margin transition"
  && quiet
       "<style>@keyframes \
        up{from{transform:translateY(8px);opacity:0}to{transform:none;opacity:1}} .a{animation:up \
        1s} .b{transition:transform .3s, opacity .3s}</style><div class=a>x</div><div \
        class=b>y</div>"
       "perf.layout-animation"
  (* Shapes inside a drawing repaint it; they are not in the page's layout. *)
  && quiet
       "<style>rect{transition:width .2s}</style><svg width=100 height=20><rect width=50 height=20 \
        /></svg>"
       "perf.layout-animation"
  (* A transition that takes no time animates nothing. *)
  && quiet "<style>.p{transition:height 0s}</style><div class=p>x</div>" "perf.layout-animation"

let%test "transition all: named, with a duration; named properties are quiet" =
  says "<style>a{transition:all .2s}</style><a href=/x>x</a>" "perf.transition-all"
    "transition: all 200 ms on <a>"
  && says "<style>a{transition:.2s}</style><a href=/x>x</a>" "perf.transition-all" "transition: all"
  && quiet "<style>a{transition:color .2s, transform .2s}</style><a href=/x>x</a>"
       "perf.transition-all"
  && quiet "<style>a{transition:all 0s}</style><a href=/x>x</a>" "perf.transition-all"

let%test "will-change: on the body, or layers over three screens; a few small ones are quiet" =
  says "<style>body{will-change:transform}</style><p>x</p>" "perf.will-change"
    "will-change: transform on <body>"
  && says
       ("<style>.c{will-change:transform;height:900px}</style>"
       ^ String.concat "" (List.init 4 (fun _ -> "<div class=c>x</div>")))
       "perf.will-change" "keeps 4 elements in layers of their own"
  && quiet
       ("<style>.c{will-change:transform;height:100px}</style>"
       ^ String.concat "" (List.init 4 (fun _ -> "<div class=c>x</div>")))
       "perf.will-change"

let%test
    "touch and wheel listeners: blocking ones that never cancel; passive or cancelling quiet \
     [budget 150ms: five scripted pages]" =
  let page js =
    "<div id=s>x</div><script>const s = document.getElementById('s');" ^ js ^ "</script>"
  in
  says
    (page "s.addEventListener('touchmove', e => { s.dataset.y = 1 })")
    "perf.passive-listener" "A touchmove listener on <div#s> holds up scrolling"
  && says
       (page "window.addEventListener('wheel', e => { s.dataset.y = 1 }, { passive: false })")
       "perf.passive-listener" "A wheel listener on the page"
  && quiet
       (page "s.addEventListener('touchmove', e => { s.dataset.y = 1 }, { passive: true })")
       "perf.passive-listener"
  (* The browser makes these passive by itself. *)
  && quiet
       (page "window.addEventListener('touchstart', e => { s.dataset.y = 1 })")
       "perf.passive-listener"
  (* A listener that cancels the scroll on purpose has to wait. *)
  && quiet
       (page "s.addEventListener('touchmove', e => { e.preventDefault() }, { passive: false })")
       "perf.passive-listener"

let%fixture tall = "<div style=\"height:3000px\">tall</div>"

let%test
    "scroll listeners: a write then a read forces a layout; a read alone does not [budget 150ms: \
     two scripted pages walked at three sizes]" =
  let page js =
    "<p id=p>x</p>" ^ tall ^ "<script>const p = document.getElementById('p');" ^ js ^ "</script>"
  in
  says
    (page
       "addEventListener('scroll', () => { p.style.width = (scrollY % 50) + 'px'; p.dataset.h = \
        p.offsetHeight })")
    "perf.scroll-layout" "A scroll listener in an inline script"
  && quiet
       (page "addEventListener('scroll', () => { p.dataset.h = p.offsetHeight })")
       "perf.scroll-layout"

let%test
    "frame loops and fast timers: still running at the end; ones that stop are quiet [budget \
     150ms: five scripted pages, walked where they keep running]" =
  let page js = "<p id=p>x</p><script>const p = document.getElementById('p');" ^ js ^ "</script>" in
  says
    (page "function f(t) { p.dataset.t = t; requestAnimationFrame(f) } requestAnimationFrame(f)")
    "perf.frame-loop" "A requestAnimationFrame loop in an inline script still runs"
  && quiet
       (page
          "let n = 0; function f(t) { p.dataset.t = t; if (++n < 30) requestAnimationFrame(f) } \
           requestAnimationFrame(f)")
       "perf.frame-loop"
  && says
       (page "setInterval(() => { p.dataset.n = Date.now() }, 16)")
       "perf.interval" "still repeats every 16 ms"
  && quiet (page "setInterval(() => { p.dataset.n = Date.now() }, 1000)") "perf.interval"
  && quiet
       (page
          "const t = setInterval(() => { p.dataset.n = 1 }, 16); setTimeout(() => \
           clearInterval(t), 500)")
       "perf.interval"

let%test
    "video: a script that plays it and never pauses it off screen; one that pauses is quiet \
     [budget 150ms: two scripted pages walked at three sizes]" =
  let page js =
    "<video id=v muted playsinline width=320 height=180></video>" ^ tall
    ^ "<script>const v = document.getElementById('v');" ^ js ^ "</script>"
  in
  says (page "v.play()") "perf.offscreen-video" "A script keeps <video#v> playing"
  && quiet
       (page "new IntersectionObserver(([e]) => e.isIntersecting ? v.play() : v.pause()).observe(v)")
       "perf.offscreen-video"
