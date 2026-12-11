(* The layout family (6.5, tier 2): what the laid-out page shows at each screen size without
   scripts, read from the boxes Blitz computes. Each rule judges the light screens: phone, tablet
   and desktop. *)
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

let rules =
  [
    overflow;
    first_screen;
    small_text;
    split;
    broken_words;
    covered;
    empty;
    contrast;
    unverified;
    no_script;
  ]

(* What a finding says when the first screen lacks a heading: other checks that explain the cause
   (a heading that starts hidden, a page that is only a script's shell) match on it. *)
let no_heading = "The first screen shows no legible main heading"
let no_action = "The first screen offers no link, button or field"

let first_screen_says prefix (d : Diagnostic.t) =
  Rule_id.to_string d.rule = "layout.first-screen" && String.starts_with ~prefix d.message

let headless = first_screen_says no_heading
let blank_first_screen d = headless d || first_screen_says no_action d
let t_h1 = Tag.v "h1"
let t_a = Tag.v "a"
let t_button = Tag.v "button"
let t_input = Tag.v "input"
let t_select = Tag.v "select"
let t_textarea = Tag.v "textarea"
let t_summary = Tag.v "summary"
let t_html = Tag.v "html"
let t_body = Tag.v "body"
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

(* ── layout.overflow ── *)

(* How wide the page lays out, and its outermost elements past the screen's right edge: x and
   right edge of each, widest first. Fixed layers and everything inside an element that clips its
   overflow are left out, as browsers leave them out of what scrolls. *)
let wide c v =
  let d = Ctx.dom c in
  let n = Dom.length d in
  let vw = float_of_int (fst (Styles.size v)) in
  let clips i = Styles.get c v i Styles.Overflow_x <> "visible" in
  let viewport_clips =
    let rec go i = i < n && (((Dom.is d i t_html || Dom.is d i t_body) && clips i) || go (i + 1)) in
    go 0
  in
  if viewport_clips then (vw, [])
  else begin
    let width = ref vw and culprits = ref [] in
    let i = ref 0 and inside_culprit = ref (-1) in
    let m = Frames.make c v in
    while !i < n do
      let k = !i in
      if
        (not (Styles.rendered c v k))
        || Styles.get c v k Styles.Position = "fixed"
        || not (settled m k)
      then i := Dom.last d k + 1
      else begin
        let x, _, w, _ = Styles.box c v k in
        let right = x +. w in
        if w > 0. then begin
          if right > !width then width := right;
          if right > vw +. 1. && k > !inside_culprit then begin
            culprits := (k, x, right) :: !culprits;
            inside_culprit := Dom.last d k
          end
        end;
        i := if clips k then Dom.last d k + 1 else k + 1
      end
    done;
    (!width, List.sort (fun (_, _, a) (_, _, b) -> compare b a) !culprits)
  end

let overflow_check =
  Check.page "layout.overflow" ~media:(Check.Screen "paper: printable.overflow, page by page")
    [ overflow ] (fun c ->
      if Styles.available c then
        let d = Ctx.dom c in
        let over =
          List.filter_map
            (fun v ->
              let width, culprits = wide c v in
              if culprits = [] then None else Some (v, width, culprits))
            screens
        in
        match over with
        | [] -> ()
        | (v, width, culprits) :: others ->
            let widest =
              List.filteri (fun k _ -> k < 3) culprits
              |> List.map (fun (i, x, r) ->
                  Printf.sprintf "%s (%.0f to %.0f px)" (Dom.label d i) x r)
            in
            let also =
              match others with
              | [] -> ""
              | l ->
                  " Also at "
                  ^ String.concat " and "
                      (List.map
                         (fun (v, w, _) -> Printf.sprintf "%s (%.0f px)" (screen_name v) w)
                         l)
                  ^ "."
            in
            let el, _, _ = List.hd culprits in
            Ctx.report c overflow ~el
              (Printf.sprintf "At %s the page scrolls sideways: %.0f px wide. Widest: %s.%s"
                 (screen_name v) width (String.concat ", " widest) also)
              ~fix:
                "Let the named element wrap, shrink or scroll inside itself (max-width: 100%, \
                 flex-wrap, overflow-x: auto on a table's container); content must reflow at phone \
                 width without scrolling sideways.")

(* ── layout.first-screen ── *)

let control d i =
  (Dom.is d i t_a && Dom.has d i "href")
  || Dom.is d i t_button || Dom.is d i t_select || Dom.is d i t_textarea || Dom.is d i t_summary
  || Dom.is d i t_input
     && not (String.lowercase_ascii (Option.value ~default:"" (Dom.attr d i "type")) = "hidden")
  || Dom.attr d i "role" = Some "button"
  || Dom.attr d i "tabindex" = Some "0"

(* Shown before any scrolling: a box of more than 2 px on the screen, legible. In an area lfm
   cannot lay out yet, the element counts as shown: that area is reported as unverified, not as a
   missing heading. *)
let on_first_screen m c v i =
  let vw, vh =
    let w, h = Styles.size v in
    (float_of_int w, float_of_int h)
  in
  let x, y, w, h = Styles.box c v i in
  (not (settled m i))
  || (w > 2. && h > 2. && x < vw && x +. w > 0. && y < vh && y +. h > 0. && legible m c v i)

let first_screen_check =
  Check.page "layout.first-screen"
    ~media:
      (Check.Screen
         "screens scroll in frames; paper is judged page by page (printable.overflow, \
          printable.space, printable.safe-margin)") [ first_screen ] (fun c ->
      if Styles.available c then begin
        let d = Ctx.dom c in
        let n = Dom.length d in
        (* Without a rendered h1, seo.headings reports the missing heading. *)
        let has_h1 = ref false in
        for i = 0 to n - 1 do
          if Dom.is d i t_h1 && Styles.rendered c Styles.phone i then has_h1 := true
        done;
        let headless = ref [] and idle = ref [] and first_h1 = ref (-1) in
        List.iter
          (fun v ->
            let m = Frames.make c v in
            let shown = on_first_screen m c v in
            let heading = ref false and action = ref false in
            for i = 0 to n - 1 do
              if (not !heading) && Dom.is d i t_h1 then begin
                if !first_h1 < 0 then first_h1 := i;
                if shown i then heading := true
              end;
              if (not !action) && control d i && shown i then action := true
            done;
            if !has_h1 && not !heading then headless := v :: !headless;
            if not !action then idle := v :: !idle)
          screens;
        if !headless <> [] then
          Ctx.report c first_screen ~el:!first_h1
            (Printf.sprintf "%s at %s." no_heading (names (List.rev !headless)))
            ~fix:
              "Let the h1 that says what the page offers appear, readable, before any scrolling at \
               every size: move it up, shrink what stands above it, or render it visible without \
               waiting for a script or an animation.";
        if !idle <> [] then
          Ctx.report c first_screen
            (Printf.sprintf "%s at %s." no_action (names (List.rev !idle)))
            ~fix:
              "Give the first screen a way to act: the tool's first input, the answer link or the \
               way to the offer."
      end)

(* ── layout.small-text ── *)

(* The text directly inside an element, unescaped. *)
let own_text d i =
  let b = Buffer.create 32 in
  let rec add = function
    | Lfm_html.Html.Text t -> Buffer.add_string b (Lfm_html.Html.unescape t)
    | Origin (_, l) -> List.iter add l
    | _ -> ()
  in
  List.iter add (Dom.children d i);
  Buffer.contents b

let small_check =
  Check.page "layout.small-text"
    ~media:(Check.Screen "paper: printable.text-size, with Text_size at 10 pt, 12 pt on the tablet")
    [ small_text ] (fun c ->
      if Styles.available c then begin
        let d = Ctx.dom c in
        let n = Dom.length d in
        (* Each element's smallest size under 9 px, and the screen it renders at. *)
        let small = Hashtbl.create 8 in
        List.iter
          (fun v ->
            let m = Frames.make c v in
            for i = 0 to n - 1 do
              if settled m i && legible m c v i && not (Ctx.Fact.get c unseen).(i) then
                let text = own_text d i in
                if String.length (String.trim text) >= 2 then
                  (* A box larger than 2 px: screen-reader helpers clipped to a pixel and what SVG
                   never paints ([defs], [title]) have none. The size is what renders: the font
                   size through every transform and an SVG's viewBox. *)
                  let _, _, w, h = Styles.box c v i in
                  if w > 2. && h > 2. then
                    let size =
                      Value.px0 (Styles.get c v i Styles.Font_size) *. Styles.scale c v i
                    in
                    if Text_size.under ~min:9. size then
                      match Hashtbl.find_opt small i with
                      | Some (s', _, _) when s' <= size -> ()
                      | _ -> Hashtbl.replace small i (size, v, Text.squash text)
            done)
          screens;
        let found = Hashtbl.fold (fun i x acc -> (i, x) :: acc) small [] |> List.sort compare in
        match found with
        | [] -> ()
        | (el, _) :: _ ->
            let shown =
              List.filteri (fun k _ -> k < 3) found
              |> List.map (fun (i, (size, v, text)) ->
                  let text = if String.length text > 30 then String.sub text 0 30 ^ "…" else text in
                  Printf.sprintf "%s (\"%s\") at %s px on %s" (Dom.label d i) text
                    (Text_size.shown size) (screen_name v))
            in
            let more =
              match List.length found - 3 with
              | k when k > 0 -> Printf.sprintf "; and %d more" k
              | _ -> ""
            in
            Ctx.report c small_text ~el
              (Printf.sprintf "Text renders under 9 px: %s%s." (String.concat "; " shown) more)
              ~fix:
                "Set text at 9 px or more where it renders, SVG labels scaled down with their \
                 drawing included; small print reads well from 12 px."
      end)

(* ── layout.split ── *)

let units =
  [
    "€";
    "EUR";
    "USD";
    "CHF";
    "GBP";
    "%";
    "‰";
    "°C";
    "°F";
    "°";
    "kg";
    "g";
    "mg";
    "ml";
    "cl";
    "l";
    "km";
    "m";
    "cm";
    "mm";
    "m²";
    "m³";
    "h";
    "min";
    "s";
    "ms";
    "kWh";
    "kW";
    "W";
    "V";
    "Hz";
    "px";
    "KB";
    "MB";
    "GB";
    "TB";
    "km/h";
    "mph";
    "x";
    "×";
    "Std.";
    "Min.";
  ]

(* A number with its unit, a currency with its number, and short compounds (E-Mail, U-Bahn). Rust's
   regex has no lookaround: the boundaries are checked against [letters], and the longest unit is
   tried first, so the answers are those of the backtracking original. *)
let patterns =
  let unit =
    List.sort (fun a b -> compare (String.length b) (String.length a)) units
    |> List.map (fun u -> String.concat "\\." (String.split_on_char '.' u))
    |> String.concat "|"
  in
  [
    Printf.sprintf {|[€$£¥]\s+\d[\d.,']*|\d[\d.,']*\s+(?:%s)|} unit;
    {|[\p{L}\p{N}]{1,2}-\p{L}{2,}|};
    {|[\p{L}\p{N}]|};
  ]

(* The byte offsets of a text where a letter or number starts, from the third pattern. *)
let letter_starts text spans =
  let a = Array.make (String.length text + 1) false in
  List.iter (fun (s, _) -> a.(s) <- true) spans;
  a

(* The start of the character before byte [i]. *)
let rec previous text i =
  if i <= 0 then -1
  else if Char.code text.[i - 1] land 0xC0 = 0x80 then previous text (i - 1)
  else i - 1

let line_of (lines : (int * int) array) b =
  let rec go k =
    if k >= Array.length lines then -1
    else
      let a, e = lines.(k) in
      if b >= a && b < e then k else go (k + 1)
  in
  go 0

(* Where values break: each match of [text] whose first and last byte lie on different lines, as
   its byte range. *)
let breaks (t : Lfm_native.Style.text) ~units ~compounds ~letters =
  let letter = letter_starts t.text letters in
  let after_ok e = e >= String.length t.text || not letter.(e) in
  let before_ok s = s = 0 || not letter.(previous t.text s) in
  List.filter
    (fun (s, e) -> e > s && line_of t.lines s <> line_of t.lines (e - 1))
    (List.filter (fun (_, e) -> after_ok e) units
    @ List.filter (fun (s, _) -> before_ok s) compounds)

let split_check =
  Check.page "layout.split"
    ~media:
      (Check.Screen
         "screens scroll in frames; paper is judged page by page (printable.overflow, \
          printable.space, printable.safe-margin)") [ split ] (fun c ->
      if Styles.available c then begin
        let d = Ctx.dom c in
        let found = ref [] and seen = Hashtbl.create 8 in
        List.iter
          (fun v ->
            let m = Frames.make c v in
            let texts = Styles.texts c v in
            (* Only texts that break at all are matched. *)
            let multi =
              List.filter
                (fun (t : Lfm_native.Style.text) -> Array.length t.lines > 1)
                (Array.to_list texts)
            in
            if multi <> [] then
              match
                Lfm_native.Regex.scan patterns
                  (List.map (fun (t : Lfm_native.Style.text) -> t.text) multi)
              with
              | Ok [| Ok u; Ok cp; Ok l |] ->
                  List.iteri
                    (fun k (t : Lfm_native.Style.text) ->
                      List.iter
                        (fun (s, e) ->
                          let owner =
                            Array.fold_left
                              (fun acc (r : Lfm_native.Style.run) ->
                                if acc < 0 && r.start <= s && s < r.stop then r.owner else acc)
                              (-1) t.runs
                          in
                          let el = if owner >= 0 then owner else t.root in
                          let value = Text.squash (String.sub t.text s (e - s)) in
                          if
                            Frames.alpha m el >= 0.15
                            && settled m el
                            && not (Hashtbl.mem seen (value, el))
                          then begin
                            Hashtbl.replace seen (value, el) ();
                            found := (el, value, v) :: !found
                          end)
                        (breaks t ~units:u.(k) ~compounds:cp.(k) ~letters:l.(k)))
                    multi
              | _ -> ())
          screens;
        match List.rev !found with
        | [] -> ()
        | (el, _, _) :: _ as all ->
            let shown =
              List.filteri (fun k _ -> k < 5) all
              |> List.map (fun (i, value, v) ->
                  Printf.sprintf "\"%s\" in %s at %s" value (Dom.label d i) (screen_name v))
            in
            let more =
              match List.length all - 5 with
              | k when k > 0 -> Printf.sprintf "; and %d more" k
              | _ -> ""
            in
            Ctx.report c split ~el
              (Printf.sprintf "A value breaks across two lines: %s%s." (String.concat "; " shown)
                 more)
              ~fix:
                "Keep a number with its unit, or a short compound like E-Mail, on one line: a \
                 no-break space (&nbsp;) or non-breaking hyphen (U+2011) inside it, or \
                 white-space: nowrap on it."
      end)

(* ── layout.broken-words: a word broken without its hyphen ── *)

let broken_check =
  Check.page "layout.broken-words"
    ~media:(Check.Screen "paper: printable.broken-words, with Word_break") [ broken_words ]
    (fun c ->
      if Styles.available c then begin
        let d = Ctx.dom c in
        let found = ref [] and seen = Hashtbl.create 8 in
        List.iter
          (fun v ->
            let m = Frames.make c v in
            Array.iter
              (fun (t : Lfm_native.Style.text) ->
                if Array.length t.lines > 1 then
                  List.iter
                    (fun (w : Word_break.t) ->
                      let owner =
                        Array.fold_left
                          (fun acc (r : Lfm_native.Style.run) ->
                            if acc < 0 && r.start <= w.break && w.break < r.stop then r.owner
                            else acc)
                          (-1) t.runs
                      in
                      let el = if owner >= 0 then owner else t.root in
                      let word = Word_break.shown t.text w in
                      if
                        Frames.alpha m el >= 0.15
                        && settled m el
                        && not (Hashtbl.mem seen (word, el))
                      then begin
                        Hashtbl.replace seen (word, el) ();
                        found := (el, word, v) :: !found
                      end)
                    (Word_break.broken t))
              (Styles.texts c v))
          screens;
        match List.rev !found with
        | [] -> ()
        | (el, _, _) :: _ as all ->
            let shown =
              List.filteri (fun k _ -> k < 5) all
              |> List.map (fun (i, word, v) ->
                  Printf.sprintf "\"%s\" in %s at %s" word (Dom.label d i) (screen_name v))
            in
            let more =
              match List.length all - 5 with
              | k when k > 0 -> Printf.sprintf "; and %d more" k
              | _ -> ""
            in
            Ctx.report c broken_words ~el
              (Printf.sprintf "A word breaks without a hyphen: %s%s." (String.concat "; " shown)
                 more)
              ~fix:
                "Let it hyphenate: hyphens: auto where it breaks, with the page's lang; or give \
                 the word room at that width."
      end)

(* ── layout.covered and layout.empty: the page frame by frame ── *)

(* Text with at least two characters that are not white space, without copying it. *)
let wordy text start stop =
  let rec go i k =
    k >= 2
    || (i < stop && go (i + 1) (match text.[i] with ' ' | '\t' | '\n' | '\r' -> k | _ -> k + 1))
  in
  go start 0

(* Each element's runs of text worth reading: at least two characters, and what of the run its
   clipping boxes let show at least 4 px each way, as that part. *)
let runs_by_owner c v m =
  let by = Hashtbl.create 64 in
  Array.iter
    (fun (t : Lfm_native.Style.text) ->
      Array.iter
        (fun (r : Lfm_native.Style.run) ->
          if r.owner >= 0 && wordy t.text r.start r.stop then
            match Frames.visible m r.owner (r.x, r.y, r.w, r.h) with
            | Some (x, y, w, h) when w >= 4. && h >= 4. ->
                Hashtbl.replace by r.owner
                  ({ r with x; y; w; h } :: Option.value ~default:[] (Hashtbl.find_opt by r.owner))
            | _ -> ())
        t.runs)
    (Styles.texts c v);
  by

let t_img = Tag.v "img"
let t_video = Tag.v "video"
let t_canvas = Tag.v "canvas"
let t_picture = Tag.v "picture"
let t_iframe = Tag.v "iframe"
let t_object = Tag.v "object"
let t_embed = Tag.v "embed"
let t_script = Tag.v "script"

let media d i =
  Dom.is d i t_img || Dom.is d i t_video || Dom.is d i t_canvas || Dom.is d i t_picture
  || Dom.is d i t_iframe || Dom.is d i t_object || Dom.is d i t_embed
  || Dom.foreign d i
     && Dom.name d i = "svg"
     &&
     let p = Dom.parent d i in
     p < 0 || not (Dom.foreign d p)

(* What hides text under it: media, its own background at half opacity or more, or a background
   image, on an element itself at half opacity or more. Transparent boxes do not. *)
let solid c v i =
  let d = Ctx.dom c in
  let get = Styles.get c v i in
  Option.value ~default:1. (float_of_string_opt (get Styles.Opacity)) >= 0.5
  && ((media d i && not (Dom.foreign d i))
     || (match Lfm_palette.Color.parse (get Styles.Background_color) with
       | col :: _ -> col.alpha >= 0.5
       | [] -> false)
     ||
     let bg = get Styles.Background_image in
     Text.contains bg "url(" || Text.contains bg "gradient(")

let fully_on_screen (vw, vh) (x, y, w, h) = x >= 0. && y >= 0. && x +. w <= vw && y +. h <= vh

let covered_check =
  Check.page "layout.covered"
    ~media:
      (Check.Screen
         "screens scroll in frames; paper is judged page by page (printable.overflow, \
          printable.space, printable.safe-margin)") [ covered ] (fun c ->
      if Styles.available c then begin
        let d = Ctx.dom c in
        let n = Dom.length d in
        let reports = ref [] in
        List.iter
          (fun v ->
            let m = Frames.make c v in
            let size = Frames.viewport m in
            (* What can cover: solid boxes inside a pinned layer. *)
            let coverers =
              List.filter
                (fun i ->
                  Frames.pinned m i >= 0 && Frames.alpha m i > 0. && settled m i && solid c v i)
                (List.init n Fun.id)
            in
            if coverers <> [] then begin
              let runs = runs_by_owner c v m in
              let owners =
                Hashtbl.fold
                  (fun el rs acc ->
                    if
                      Frames.pinned m el < 0
                      && settled m el && legible m c v el
                      && not (Ctx.Fact.get c unseen).(el)
                    then (el, List.rev rs) :: acc
                    else acc)
                  runs []
                |> List.sort compare
              in
              (* The layer over a run in this frame, if any. *)
              let cover f el (r : Lfm_native.Style.run) =
                let y = r.y +. Frames.shift f el in
                let cx = r.x +. (r.w /. 2.) and cy = y +. (r.h /. 2.) in
                List.find_map
                  (fun k ->
                    let x, y, w, h = Frames.rect f k in
                    if
                      cx >= x
                      && cx <= x +. w
                      && cy >= y
                      && cy <= y +. h
                      && (not (Frames.inside d k el))
                      && (not (Frames.inside d el k))
                      && Frames.paint m k > Frames.paint m el
                    then Some (Frames.pinned m k)
                    else None)
                  coverers
              in
              (* Shown in this frame: its first run fully on screen, and what covers it. *)
              let shown f el rs =
                List.find_map
                  (fun (r : Lfm_native.Style.run) ->
                    if fully_on_screen size (r.x, r.y +. Frames.shift f el, r.w, r.h) then
                      Some (cover f el r)
                    else None)
                  rs
              in
              let seen = Hashtbl.create 64 and hidden = Hashtbl.create 8 in
              List.iter
                (fun scroll ->
                  let f = Frames.frame m ~scroll in
                  List.iter
                    (fun (el, rs) ->
                      match shown f el rs with
                      | Some None -> Hashtbl.replace seen el ()
                      | Some (Some layer) -> (
                          let _, vh = size in
                          match Hashtbl.find_opt hidden el with
                          | Some (l, from, _) -> Hashtbl.replace hidden el (l, from, scroll +. vh)
                          | None -> Hashtbl.replace hidden el (layer, scroll, scroll +. vh))
                      | None -> ())
                    owners)
                (Frames.scrolls m);
              (* Text covered in every frame is read again in finer steps: what passes under a
                 layer between two frames is readable somewhere. *)
              let suspects =
                List.filter
                  (fun (el, _) -> Hashtbl.mem hidden el && not (Hashtbl.mem seen el))
                  owners
                |> List.filteri (fun k _ -> k < 12)
              in
              let _, vh = size in
              let readable (el, rs) =
                let _, top, _, h = Styles.box c v el in
                let step = Float.max 40. (vh /. 10.) in
                let rec go s =
                  s <= top +. h
                  &&
                  let f = Frames.frame m ~scroll:s in
                  List.exists
                    (fun (r : Lfm_native.Style.run) ->
                      fully_on_screen size (r.x, r.y +. Frames.shift f el, r.w, r.h)
                      && cover f el r = None)
                    rs
                  || go (s +. step)
                in
                go (Float.max 0. (top -. vh))
              in
              match List.filter (fun s -> not (readable s)) suspects with
              | [] -> ()
              | (el, _) :: rest ->
                  let layer, from, upto = Hashtbl.find hidden el in
                  let msg =
                    if rest = [] then
                      Printf.sprintf
                        "At %s %s covers the text of %s in every frame that shows it (page %.0f \
                         to                          %.0f px)"
                        (screen_name v) (Dom.label d layer) (Dom.label d el) from upto
                    else
                      Printf.sprintf
                        "At %s %s covers the text of %s and %d more elements in every frame \
                         that                          shows them (from page %.0f px)"
                        (screen_name v) (Dom.label d layer) (Dom.label d el) (List.length rest) from
                  in
                  reports := (el, msg) :: !reports
            end)
          screens;
        match List.rev !reports with
        | [] -> ()
        | (el, _) :: _ as all ->
            Ctx.report c covered ~el
              (String.concat "; " (List.map snd all) ^ ".")
              ~fix:
                "Give the text a zone the pinned element never overlaps at this size, shrink or \
                 unpin the element, or let the text scroll above it."
      end)

(* Scripts that may reveal what the HTML hides: judged once scripts run, not here. *)
let scripted d =
  let n = Dom.length d in
  let rec go i =
    i < n
    && ((Dom.is d i t_script
        && (not (Dom.in_template d i))
        &&
        match
          String.lowercase_ascii (String.trim (Option.value ~default:"" (Dom.attr d i "type")))
        with
        | "" | "module" | "text/javascript" | "application/javascript" -> true
        | _ -> false)
       || go (i + 1))
  in
  go 0

(* A screen size by its width, as the frames name it. *)
let screen_of_width w =
  List.find_opt (fun v -> fst (Styles.size v) = w) screens |> Option.value ~default:Styles.phone

let report_empty c all =
  match all with
  | [] -> ()
  | all ->
      let shown =
        List.filteri (fun k _ -> k < 4) all
        |> List.map (fun (v, from, upto, faint) ->
            Printf.sprintf "%s at %s from %.0f to %.0f px"
              (if faint then "only faded content" else "no legible text or image")
              (screen_name v) from upto)
      in
      let more =
        match List.length all - 4 with k when k > 0 -> Printf.sprintf "; and %d more" k | _ -> ""
      in
      Ctx.report c empty
        (Printf.sprintf "The page shows %s%s." (String.concat "; " shown) more)
        ~fix:
          "Every frame needs legible content or an obvious continuation: tighten the spacing, let \
           each item stay legible until the next arrives, fade whole units, keep a cue inside \
           pinned parts."

let empty_check =
  Check.page "layout.empty" ~media:(Check.Screen "paper: printable.space, page by page") [ empty ]
    (fun c ->
      (* A page whose scripts change it or respond to scrolling is judged as they leave each
         frame; one whose scripts do neither, as served. *)
      match Styles.script c with
      | Some { empty = Some stretches; _ } ->
          report_empty c
            (List.map
               (fun (s : Lfm_native.Style.stretch) ->
                 (screen_of_width s.width, s.from, s.upto, s.faint))
               stretches)
      | Some { empty = None; _ } | None ->
          if Styles.available c && (Styles.script c <> None || not (scripted (Ctx.dom c))) then begin
            let d = Ctx.dom c in
            let n = Dom.length d in
            let stretches = ref [] in
            List.iter
              (fun v ->
                let m = Frames.make c v in
                let vw, vh = Frames.viewport m in
                let runs = runs_by_owner c v m in
                let visible (x, y, w, h) =
                  let w = Float.min (x +. w) vw -. Float.max x 0.
                  and h = Float.min (y +. h) vh -. Float.max y 0. in
                  if w > 0. && h > 0. then w *. h else 0.
                in
                let backgrounds =
                  List.filter
                    (fun i ->
                      Frames.alpha m i > 0.
                      && Text.contains (Styles.get c v i Styles.Background_image) "url(")
                    (List.init n Fun.id)
                in
                let images =
                  List.filter (fun i -> Frames.alpha m i > 0. && media d i) (List.init n Fun.id)
                in
                (* Legible, faint (from 15 % opacity) or nothing, in one frame. *)
                let judge scroll =
                  let f = Frames.frame m ~scroll in
                  let faint = ref false in
                  let ok i =
                    (not (settled m i))
                    || (not (Frames.chrome m i))
                       && Styles.get c v i Styles.Visibility = "visible"
                       &&
                       let a = Frames.alpha m i in
                       if a >= 0.5 then true
                       else (
                         if a >= 0.15 then faint := true;
                         false)
                  in
                  let legible =
                    List.exists
                      (fun i ->
                        let ((_, _, w, h) as r) = Frames.rect f i in
                        w >= 64. && h >= 64. && visible r >= 48. *. 48. && ok i)
                      images
                    || List.exists
                         (fun i -> visible (Frames.rect f i) >= 0.25 *. vw *. vh && ok i)
                         backgrounds
                    || Hashtbl.fold
                         (fun el rs acc ->
                           acc
                           || List.exists
                                (fun (r : Lfm_native.Style.run) ->
                                  visible (r.x, r.y +. Frames.shift f el, r.w, r.h) >= 16.)
                                rs
                              && ok el)
                         runs false
                  in
                  if legible then None else Some !faint
                in
                let frames =
                  List.filter_map
                    (fun s -> Option.map (fun faint -> (s, faint)) (judge s))
                    (Frames.scrolls m)
                in
                (* Consecutive empty frames are one stretch. *)
                let rec merge = function
                  | [] -> []
                  | (s, faint) :: rest ->
                      let rec take last = function
                        | (s', f') :: more when s' -. last <= vh && f' = faint -> take s' more
                        | more -> (last, more)
                      in
                      let last, more = take s rest in
                      (v, s, last +. vh, faint) :: merge more
                in
                stretches := !stretches @ merge frames)
              screens;
            report_empty c !stretches
          end)

(* ── layout.contrast ── *)

module C = Lfm_palette.Color

(* Chrome's canvas when a page allows dark and dark is asked for. *)
let dark_canvas = C.of_srgb (18. /. 255.) (18. /. 255.) (18. /. 255.) 1.

let weight s =
  match String.trim s with
  | "bold" | "bolder" -> 700
  | "normal" | "lighter" -> 400
  | w -> Option.value ~default:400 (int_of_string_opt w)

type contrast = {
  ratio : float;
  said : unit -> string;
  need : float;
  variant : Styles.variant;
  flat : bool;
}

(* The lowest ratio of each element's text on each screen, by element * 8 + the screen's index:
   every one with [all], else only those below the minimum (what the checks read, and all a build
   pays for). *)
let measure ~all c : (int, contrast) Hashtbl.t =
  let low = Hashtbl.create (if all then 256 else 8) in
  if not (Styles.available c) then low
  else begin
    let d = Ctx.dom c in
    let n = Dom.length d in
    (* Colours parsed once per distinct style: elements and screens alike share rows. *)
    let parsed = Hashtbl.create 32 in
    let colour v i prop tag =
      let row = Styles.row c v i in
      if row < 0 then None
      else
        match Hashtbl.find_opt parsed (row, tag) with
        | Some col -> col
        | None ->
            let col = match C.parse (Styles.get c v i prop) with x :: _ -> Some x | [] -> None in
            Hashtbl.replace parsed (row, tag) col;
            col
    in
    List.iter
      (fun v ->
        let m = Frames.make c v in
        let get i p = Styles.get c v i p in
        (* The canvas: the root's background, else the body's (browsers paint the whole
               canvas with it), else the browser's own, dark where the page allows dark. *)
        let find tag =
          let rec go i = if i >= n then -1 else if Dom.is d i tag then i else go (i + 1) in
          go 0
        in
        let html = find t_html and body = find t_body in
        let opaque i =
          if i < 0 then None
          else
            match colour v i Styles.Background_color 1 with
            | Some col when col.alpha > 0. -> Some col
            | _ -> None
        in
        let base =
          if Styles.dark v && html >= 0 && Text.contains (get html Styles.Color_scheme) "dark" then
            dark_canvas
          else C.white
        in
        let canvas =
          match opaque html with
          | Some col -> C.over col base
          | None -> ( match opaque body with Some col -> C.over col base | None -> base)
        in
        let propagated = match opaque html with Some _ -> html | None -> body in
        (* What paints a colour: the candidates for a flat ground, with their colour. *)
        let painters =
          List.filter_map
            (fun i ->
              if Frames.alpha m i <= 0. || i = propagated || (i = html && propagated = body) then
                None
              else
                match colour v i Styles.Background_color 1 with
                | Some col when col.alpha > 0. ->
                    Some (i, { col with alpha = col.alpha *. Frames.alpha m i })
                | _ -> None)
            (List.init n Fun.id)
        in
        Array.iter
          (fun (t : Lfm_native.Style.text) ->
            Array.iter
              (fun (r : Lfm_native.Style.run) ->
                let el = r.owner in
                (* What of the run shows: boxes that clip their overflow cut it. *)
                match if el < 0 then None else Frames.visible m el (r.x, r.y, r.w, r.h) with
                | None -> ()
                | Some (x, y, w, h) -> (
                    let r = { r with x; y; w; h } in
                    if
                      r.w >= 4. && r.h >= 4. && wordy t.text r.start r.stop
                      && Frames.gap m el = None
                      && legible m c v el
                      && not (Ctx.Fact.get c unseen).(el)
                    then
                      let transparent_fill =
                        match colour v el Styles.Text_fill_color 2 with
                        | Some f -> f.alpha = 0.
                        | None -> false
                      in
                      match colour v el Styles.Color 0 with
                      | Some fg when not transparent_fill ->
                          let fg = { fg with alpha = fg.alpha *. Frames.alpha m el } in
                          let size = Value.px0 (get el Styles.Font_size) *. Styles.scale c v el in
                          let need =
                            Contrast.need ~px:size ~bold:(weight (get el Styles.Font_weight) >= 700)
                          in
                          let flat = r.ground = None in
                          let verdict =
                            match r.ground with
                            | Some g -> Contrast.judge ~fg ~flat:canvas ~varied:g ()
                            | None ->
                                let cx = r.x +. (r.w /. 2.) and cy = r.y +. (r.h /. 2.) in
                                let own = Frames.paint m el in
                                let ground =
                                  List.filter
                                    (fun (i, _) ->
                                      let x, y, w, h = Styles.box c v i in
                                      cx >= x
                                      && cx <= x +. w
                                      && cy >= y
                                      && cy <= y +. h
                                      && (Frames.paint m i <= own || Frames.inside d el i))
                                    painters
                                  |> List.sort (fun (a, _) (b, _) ->
                                      compare (Frames.paint m a, a) (Frames.paint m b, b))
                                  |> List.fold_left (fun g (_, col) -> C.over col g) canvas
                                in
                                Contrast.judge ~fg ~flat:ground ()
                          in
                          let ratio = verdict.ratio in
                          let said () =
                            if verdict.varied then
                              Printf.sprintf "%s on an image or gradient, as %s as %s in places"
                                (C.to_hex fg)
                                (if verdict.lighter then "light" else "dark")
                                (C.to_hex verdict.ground)
                            else
                              Printf.sprintf "%s on %s" (C.to_hex verdict.ink)
                                (C.to_hex verdict.ground)
                          in
                          if all || ratio < need -. 0.005 then begin
                            let key = (el * 8) + Styles.variant_index v in
                            match Hashtbl.find_opt low key with
                            | Some x when x.ratio <= ratio -> ()
                            | _ -> Hashtbl.replace low key { ratio; said; need; variant = v; flat }
                          end
                      | _ -> ()))
              t.runs)
          (Styles.texts c v))
      Styles.all;
    low
  end

let contrasts = Ctx.Fact.v "layout.contrasts" (measure ~all:true)

let contrast_of c i v =
  Hashtbl.find_opt (Ctx.Fact.get c contrasts) ((i * 8) + Styles.variant_index v)

let low_contrast =
  Ctx.Fact.v "layout.low-contrast" (fun c ->
      Hashtbl.fold (fun key x acc -> (key / 8, x) :: acc) (measure ~all:false c) []
      |> List.sort (fun (i, a) (j, b) -> compare (a.ratio, i, a.variant) (b.ratio, j, b.variant)))

let contrast_check =
  Check.page "layout.contrast"
    ~media:(Check.Screen "paper: printable.contrast, with Contrast on the paper's ground")
    [ contrast ] (fun c ->
      let d = Ctx.dom c in
      (* Each element once, at its lowest ratio (the list is lowest first). *)
      let seen = Hashtbl.create 8 in
      let found =
        List.filter_map
          (fun (i, x) ->
            if Hashtbl.mem seen i then None
            else (
              Hashtbl.replace seen i ();
              Some (i, x)))
          (Ctx.Fact.get c low_contrast)
      in
      match found with
      | [] -> ()
      | (el, _) :: _ ->
          let shown =
            List.filteri (fun k _ -> k < 5) found
            |> List.map (fun (i, x) ->
                Printf.sprintf "%s has %.2f:1 (%s), needs %.1f:1, at %s%s" (Dom.label d i)
                  (Float.of_int (truncate (x.ratio *. 100.)) /. 100.)
                  (x.said ()) x.need (screen_name x.variant)
                  (if Styles.dark x.variant then " in dark" else ""))
          in
          let more =
            match List.length found - 5 with
            | k when k > 0 -> Printf.sprintf "; and %d more" k
            | _ -> ""
          in
          Ctx.report c contrast ~el
            (Printf.sprintf "Text below the WCAG contrast minimum: %s%s." (String.concat "; " shown)
               more)
            ~fix:
              "Darken or lighten the text or its ground until it reaches the ratio; large text (24 \
               px, or 18.7 px bold) needs 3:1, other text 4.5:1. Over an image, give the text a \
               scrim or a solid ground of its own.")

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
    overflow_check;
    first_screen_check;
    small_check;
    split_check;
    broken_check;
    covered_check;
    empty_check;
    contrast_check;
  ]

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
      Text.contains m "700 px wide. Widest: <div> (0 to 600 px)." && not (Text.contains m "<p>")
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
       (fun (_, m) -> Text.contains m "main heading")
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

let%test "split: matched only on lines that break, with the boundaries of the original" =
  let t lines text = { Lfm_native.Style.root = 0; text; lines; runs = [||] } in
  let one = t [| (0, 7); (7, 8) |] "49 € x" in
  (* "49 €" spans bytes 0..6 ("€" is three bytes), line one ends after the space. *)
  breaks (t [| (0, 3); (3, 6) |] "49 €") ~units:[ (0, 6) ] ~compounds:[] ~letters:[ (0, 1); (1, 2) ]
  = [ (0, 6) ]
  && breaks one ~units:[ (0, 6) ] ~compounds:[] ~letters:[ (0, 1); (1, 2); (7, 8) ] = []
  && breaks
       (t [| (0, 4); (4, 7) |] "5 mx")
       ~units:[ (0, 3) ]
       ~compounds:[]
       ~letters:[ (0, 1); (2, 3); (3, 4) ]
     = []
  && breaks
       (t [| (0, 3); (3, 7) |] "AB-CD")
       ~units:[]
       ~compounds:[ (1, 5) ]
       ~letters:[ (0, 1); (1, 2); (3, 4); (4, 5) ]
     = []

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
    "unverified: subgrid, perspective, multi-column layout and SVG filters are named, and left out \
     of the checks" =
  says
    (page
       "<h1>Title</h1><div style=\"display:grid;grid-template-columns:100px 200px\"><div \
        class=cards style=\"display:grid;grid-column:1/3;grid-template-columns:subgrid\"><p \
        style=\"width:900px\">wide inside the subgrid</p></div></div><div class=flip \
        style=\"perspective:600px\">x</div><div class=rules \
        style=\"columns:2\"><p>a</p><p>b</p></div><img alt=a style=\"filter:url(#warp)\" width=10 \
        height=10>")
    "layout.unverified"
    "<div.cards> uses subgrid; <div.flip> uses 3D perspective; <div.rules> uses multi-column \
     layout (columns); <img> uses SVG filters"
  && quiet
       (page
          "<h1>Title</h1><div style=\"display:grid;grid-template-columns:100px 200px\"><div \
           style=\"display:grid;grid-column:1/3;grid-template-columns:subgrid\"><p \
           style=\"width:900px\">wide inside the subgrid</p></div></div>")
       "layout.overflow"
  && quiet
       (page "<h1>Title</h1><p>An ordinary page.</p><div style=\"transform:translateZ(0)\">z</div>")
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
           (fun (r, m) -> r = "layout.first-screen" && Text.contains m "heading")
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
