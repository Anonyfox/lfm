(* The layout family's shared ground (6.5, tier 2): its rules, what a first-screen finding says,
   the screens each rule judges, and what a visitor can read on them. *)
open Lfm_base

let overflow =
  Rule.define "layout.overflow" ~severity:Severity.Warning
    "The page never scrolls sideways, at any screen size."
    ~help:
      "Warns when, laid out at 390, 768 or 1440 px wide, an element reaches past the right edge of \
       the screen, so the page scrolls sideways; it names the widest elements. Content inside an \
       element that clips or scrolls (overflow other than visible) and fixed layers do not count, \
       as in browsers. A page that scrolls sideways on a phone feels broken and hides its edge. \
       Let the named element wrap, shrink or scroll inside itself."

let first_screen =
  Rule.define "layout.first-screen" ~severity:Severity.Warning
    "The first screen shows the main heading and a way to act, at every screen size."
    ~help:
      "Warns when, before any scrolling at 390, 768 or 1440 px wide, no h1 is legible (on screen, \
       more than 2 px in each direction, at 50 % opacity or more), or no link, button, field or \
       summary is. Visitors decide on the first screen whether the page is for them and what to \
       do; one that shows neither what the page offers nor a way to act loses them. Let the h1 and \
       the first action appear, readable, before any scrolling."

let small_text =
  Rule.define "layout.small-text" ~severity:Severity.Warning "Text renders at 9 px or more."
    ~help:
      "Warns for legible text (at least two characters, on a box larger than 2 px, at 50 % opacity \
       or more) whose font size renders under 9 CSS px at any screen size, SVG text scaled with \
       its drawing included. Nobody reads it without zooming. Set text at 9 px or more where it \
       renders; small print reads well from 12 px."

let split =
  Rule.define "layout.split" ~severity:Severity.Warning
    "A number stays on one line with its unit, a short compound with its hyphen."
    ~help:
      "Warns when, laid out at 390, 768 or 1440 px wide, a line breaks between a number and its \
       unit or currency (49 | €, 3 | kg, 20 | %) or inside a short compound at its hyphen (E- | \
       Mail). The two halves read as two values. Put a no-break space (&nbsp;) or a non-breaking \
       hyphen (U+2011) inside it, or white-space: nowrap on it."

let broken_words =
  Rule.define "layout.broken-words" ~severity:Severity.Warning
    "Words break at a hyphen, or not at all."
    ~help:
      "Warns when, laid out at 390, 768 or 1440 px wide, a line breaks inside a word without a \
       hyphen, as overflow-wrap: anywhere or word-break: break-all do to a word too long for its \
       box: Versicherungs | vergleich reads as two words, and browsers draw it so. Let it \
       hyphenate: hyphens: auto with the page's lang breaks at a syllable and draws the hyphen \
       (lfm hyphenates as browsers do, so such breaks are not reported). Or give the word room: a \
       wider box, a shorter word, a smaller size at that width."

let covered =
  Rule.define "layout.covered" ~severity:Severity.Warning
    "No pinned layer covers text in every frame that shows it."
    ~help:
      "Warns when, scrolling the page half a screen at a time at 390, 768 or 1440 px wide, a fixed \
       or sticky layer at least a fifth of the screen tall paints over text (with its own \
       background or media, at half opacity or more) in every position where the text is on \
       screen, so it can never be read. Text that only passes under a header while scrolling is \
       fine. Give the text a zone the pinned layer never overlaps at that size, shrink or unpin \
       the layer, or let the text scroll above it."

let empty =
  Rule.define "layout.empty" ~severity:Severity.Warning
    "Every frame of the page shows legible text or an image."
    ~help:
      "Warns when, scrolling half a screen at a time at 390, 768 or 1440 px wide, a stretch of the \
       page shows no legible text, image or large background (at half opacity or more, outside \
       fixed bars and thin sticky headers), or only faded content. Visitors stop scrolling where \
       nothing seems to come. A page whose scripts change it or respond to scrolling is judged as \
       they leave each frame: scrolled half a screen at a time, with a second at each position for \
       what scrolling reveals. Tighten the spacing, keep each item legible until the next arrives, \
       fade whole units, keep a cue inside pinned parts."

let contrast =
  Rule.define "layout.contrast" ~severity:Severity.Warning
    "Text reaches the WCAG contrast minimum on the ground it really stands on."
    ~help:
      "Warns for legible text below 4.5:1 against its ground (3:1 from 24 px, or 18.7 px bold), at \
       any screen size in light and dark. The ground is what paints under the text: flat colours \
       composed in paint order on the page's canvas, or, over an image, gradient, video or filter, \
       the painted pixels with the text left out, judged by their worst tenth. Low contrast loses \
       readers in sunlight, on cheap screens and with weak eyes. Darken or lighten the text or its \
       ground, or give text over an image its own scrim."

let unverified =
  Rule.define "layout.unverified" ~severity:Severity.Warning
    "Every part of the page is one lfm can lay out and paint, so its checks cover it."
    ~help:
      "Warns for areas that use what lfm's layout engine does not lay out or paint yet (subgrid, a \
       3D perspective, multi-column layout, SVG filters through filter: url()), naming the element \
       and the feature. The layout, contrast and frame checks leave those areas out rather than \
       judge them on wrong geometry, so nothing there is verified. Check them by eye in a browser \
       at phone and desktop width, or reach the same design without the feature; the warning goes \
       once lfm covers it."

let no_script =
  Rule.define "layout.no-script" ~severity:Severity.Warning
    "Without JavaScript the page shows its main heading and most of its words."
    ~help:
      "Warns when, at 390×844, the first screen without JavaScript shows no legible main heading \
       while the page with its scripts run does, or when it shows fewer than half the words the \
       scripted page shows (from 40 words). Finished CSS animations count in both. Readers whose \
       script fails, crawlers that do not run scripts and assistants that read the HTML see only \
       the first version. Put the heading, the offer and the explanations in the HTML; let scripts \
       compute and enhance."

(* What a finding says when the first screen lacks a heading: other checks that explain the cause
   (a heading that starts hidden, a page that is only a script's shell) match on it. *)
let no_heading = "The first screen shows no legible main heading"
let no_action = "The first screen offers no link, button or field"

let first_screen_says prefix (d : Diagnostic.t) =
  Rule_id.to_string d.rule = "layout.first-screen" && String.starts_with ~prefix d.message

let headless = first_screen_says no_heading
let blank_first_screen d = headless d || first_screen_says no_action d
let screens = List.filter (fun v -> not (Styles.dark v)) Styles.all

let screen_name v =
  let w, h = Styles.size v in
  Printf.sprintf "%d×%d" w h

let names vs = String.concat " and " (List.map screen_name vs)

(* An element a visitor reads: shown at half opacity or more, visible, not inside a closed dialog
   or details. *)
let legible m c v i =
  Frames.alpha m i >= 0.5
  && Styles.get c v i Styles.Visibility = "visible"
  && not (Dom.closed (Ctx.dom c) i)

(* Boxes lfm can trust: outside every area whose layout it cannot verify yet ([Frames.gap]). *)
let settled m i = match Frames.gap m i with Some g -> not g.geometry | None -> true

(* Elements markup keeps from every reader ([script], [hidden] text, [aria-hidden]…), once per
   page. *)
let unseen =
  Ctx.Fact.v "layout.unseen" (fun c ->
      let d = Ctx.dom c in
      Array.init (Dom.length d) (fun i -> Readable.never_shown (Dom.name d i) (Dom.attrs d i)))

(* Text with at least two characters that are not white space, without copying it. *)
let wordy text start stop =
  let rec go i k =
    k >= 2
    || (i < stop && go (i + 1) (match text.[i] with ' ' | '\t' | '\n' | '\r' -> k | _ -> k + 1))
  in
  go start 0
