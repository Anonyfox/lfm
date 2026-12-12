(* The design family (section 13): the look of generated pages, read from computed styles at every
   viewport and scheme. One analysis per page finds signals: a strong one is a recognisable stock
   signature and an error of its rule; a weak one is common in generated pages and in deliberate
   design alike, so it only counts towards design.defaults. An element under data-reason is exempt
   and counted as justified. Ported from Go lfm's rules_design.go, its stock lists included. *)
open Lfm_base
module Color = Lfm_palette.Color
module Stock = Lfm_palette.Stock

let exempt =
  " Deliberate? Keep it and add data-reason=\"why this subject needs it\" on the element."

let define id summary help = Rule.define id summary ~help:(help ^ exempt)

let palette =
  define "design.palette" "No stock generator accent colours and no violet gradients."
    "Errors for Tailwind's stock indigo, violet and purple accents (v3 hex and v4 OKLCH) and \
     Bootstrap's primary blue wherever an element computes to one (text, background, border, \
     shadow, SVG paint), and for gradients with a violet stop whose coloured stops are all violet, \
     blue or pink, at every viewport and in both schemes. Visitors read these palettes as \
     generated, which makes the offer look less considered. Take colours from the product's real \
     materials, place or brand and name each role."

let gradient_text =
  define "design.gradient-text" "No text filled with a gradient."
    "Errors for text painted with a gradient through background-clip: text and a transparent text \
     fill. It is one of the most recognisable generated-page tells and often loses contrast. Carry \
     emphasis with size, weight, position or a solid colour."

let glow =
  define "design.glow" "No blurred decorative orbs or coloured glow shadows."
    "Errors for two or more heavily blurred (24 px or more) round or radial shapes, and for \
     coloured zero-offset glows of 20 px or more on three or more elements. Floating blobs and \
     neon glows are stock generated atmosphere and say nothing about the product. Use a real \
     subject image, a flat field, or glow only where something emits light."

let eyebrows =
  define "design.eyebrows" "No small tracked uppercase labels restating the heading below them."
    "Errors for a short uppercase label, tracked or small, placed right before an h1 to h3 when it \
     carries no information of its own (no figure, or one that repeats the heading). It restates \
     the heading and is a generator default. Delete it or merge it into the heading; labels for \
     time, step, price or status are fine."

let type_ =
  define "design.type" "No single stock sans for headline and body, no styled accent word."
    "Errors when one of the stock sans families generators default to, or the system font, sets \
     both the h1 and the body with no heading in another face, and when one or two words inside a \
     headline are set apart in italic and another face, or in a gradient. Both are the default \
     typography of generated pages. Choose a display face for this subject and keep a readable \
     text face, and set each headline in one face and colour."

let emoji =
  define "design.emoji" "No emoji as headings, buttons, labels or list bullets."
    "Errors for emoji in headings, buttons, short links, summaries, labels, legends, table headers \
     and terms, or as list bullets. Emoji as interface decoration reads as generated and is \
     announced verbatim by screen readers. Remove it or use a purpose-made glyph or a typographic \
     bullet; emoji in body copy is fine."

let hero =
  define "design.hero" "No pill badge above the hero headline, no stock centred hero."
    "Errors for a pill-shaped or \"New\"/\"Introducing\" badge before the first h1, and for the \
     formula of badge, centred h1, subline and two buttons. This is the most common generated hero \
     and tells visitors nothing specific. Lead with the product, object or action; keep a badge \
     only for a real, dated status, as plain text."

let cards =
  define "design.cards"
    "No rows of three or more identical cards each led by an icon and a heading."
    "Errors for three or more structurally identical siblings that each start with an icon and a \
     heading. The icon-card feature grid is the stock generated layout and flattens items of \
     different weight into equals. Lay out by content: a lead item, a comparison table, a sequence \
     or a list; keep equal cards for true peers."

let stats =
  define "design.stats" "No strips of three or more big round numbers with small labels."
    "Errors for three or more sibling blocks showing round figures such as 10k+, 99.9 % or 50+, \
     outside forms and tables. Unsourced vanity numbers read as filler and erode trust. Show a \
     specific, sourced number next to the claim it proves, or remove the strip."

let stripes =
  define "design.stripes" "No coloured left-border accent stripes on cards."
    "Errors when a 2 to 8 px left border is the only border on two or more boxes with a surface \
     (background, radius, shadow or padding); quotations, list items, table cells and diffs are \
     excluded. The side stripe is a strong generated-card fingerprint. Separate items by tone, \
     spacing or a meaningful marker."

let glass =
  define "design.glass" "No backdrop blur on three or more elements."
    "Errors when backdrop-filter: blur() applies to three or more elements. Reflexive \
     glassmorphism looks generated, hurts text contrast and costs rendering time on phones. Use \
     solid surfaces and keep blur for the one layer that truly floats over content."

let surfaces =
  define "design.surfaces" "No Tailwind default soft shadow repeated across three or more boxes."
    "Errors when three or more boxes compute to one of Tailwind's default shadow geometries \
     (shadow-sm to shadow-2xl). The uniform card-kit surface flattens hierarchy and reads as a \
     template. Vary shape and elevation by role, and use shadows only for layers that float."

let motion =
  define "design.motion" "No scroll-reveal animation on four or more blocks."
    "Errors for four or more blocks with a scroll-reveal hook (data-aos, data-reveal, reveal or \
     fade-up classes) or an animation whose first frame is invisible. Uniform fade-and-rise on \
     every section delays content and signals a template. Spend motion on one moment tied to the \
     concept and on feedback for interaction."

let arrows =
  define "design.arrows" "No arrow glyphs appended to most buttons and links."
    "Errors when at least half of four or more buttons or links end in an arrow glyph; \
     external-link arrows and links inside prose are excluded. Arrows on everything stop meaning \
     direction and read as a generator habit. Keep an arrow only where it states a direction: \
     external, next step or scroll."

let chrome =
  define "design.chrome" "No repeated \"A · B · C\" meta strings or fake window dots."
    "Errors for four or more middot-separated meta strings and for fake red, yellow and green \
     window-control dots framing a product image. Both are template chrome that adds no \
     information. Write the information as a sentence, labelled value or list, and show the real \
     interface without a fake frame."

let mono =
  define "design.mono" "No monospace on eight or more labels and captions that are not code."
    "Errors when a monospace face sets eight or more labels or captions that are not code, data, \
     times, tables or form controls; console-style microcopy is a generated default and is harder \
     to read. Set labels in the text face, with tabular figures for numbers, and keep mono for \
     code and technical values."

let proof =
  define "design.proof" "No generic \"trusted by\" claims, placeholder faces or stock photos."
    "Errors for generic proof claims such as \"trusted by\", \"as seen on\" or \"join 10,000+ \
     teams\", and for images from placeholder services (pravatar, randomuser, ui-avatars, picsum) \
     or stock hosts (Unsplash, Pexels, Shutterstock, iStock), in an img, a source or a CSS \
     background. Visitors recognise stand-in faces and unverifiable claims as fabricated, which \
     undermines the real proof. Show verifiable proof next to the claim it supports, with real \
     permitted photos, or remove it."

let sections =
  define "design.sections" "No assembly of four or more stock landing-page sections."
    "Errors when four or more stock sections appear: how it works, testimonials, pricing, FAQ, \
     logo strip, feature grid or stat strip. Assembling the default section list makes the page \
     read as a template instead of an argument for this offer. Keep a section only when it makes \
     its own claim or does its own job for this product."

let kit =
  define "design.kit" "Component-kit theme tokens are set, not left at the kit's defaults."
    "Errors when four or more custom properties on the root or body hold the exact default theme \
     values of shadcn/ui (its slate and zinc HSL tokens or its OKLCH neutrals); two or three only \
     count in design.defaults. An unthemed kit is the most recognisable generated look: the page \
     wears the kit's identity instead of its own. Set the tokens from the concept's palette, type \
     and form."

let defaults =
  Rule.define "design.defaults" ~severity:Severity.Warning
    "Generator-default design signals do not pile up on one page."
    ~help:
      "Warns when four or more distinct generator-default signals appear including at least one \
       reported finding, or five weaker ones; weak signals alone never warn on their own. \
       Individually defensible choices add up to a page visitors recognise as generated. Decide \
       palette, type, shape, motion and layout from the subject and remove patterns you cannot \
       justify. Mark each deliberate one with data-reason=\"…\"; the finding counts how many are \
       justified."

let rules =
  [
    palette;
    gradient_text;
    glow;
    eyebrows;
    type_;
    emoji;
    hero;
    cards;
    stats;
    stripes;
    glass;
    surfaces;
    motion;
    arrows;
    chrome;
    mono;
    proof;
    sections;
    kit;
    defaults;
  ]

(* ── The analysis ── *)

type signal = {
  rule : Rule.t;
  kind : string;  (** What design.defaults lists. *)
  strong : bool;
  el : int option;
  message : string;
  fix : string;
}

type a = {
  c : Ctx.t;
  d : Dom.t;
  n : int;
  shown : bool array;  (** Rendered in some variant, not template content, not closed. *)
  variants : Styles.variant list;
      (** The variants with styles of their own: one whose every element has the row of an earlier
          one says nothing new. The phone first. *)
  texts : string option array;
  kid_lists : int list option array;
  class_lists : string list option array;
  mutable signals : signal list;  (** Newest first. *)
  justified : (string, unit) Hashtbl.t;  (** Kinds an exempt element would have shown. *)
  seen : (string, unit) Hashtbl.t;
  colors : (string, Color.t list) Hashtbl.t;
}

(* Kinds another check reads back (the stock sections a page has): named once, so the two cannot
   drift apart. *)
let icon_cards = "icon-card grid"
let proof_furniture = "proof furniture"
let stat_strip = "stat strip"

let once a key =
  if Hashtbl.mem a.seen key then false
  else (
    Hashtbl.replace a.seen key ();
    true)

let add a ?el ?(strong = false) ?(message = "") ?(fix = "") rule kind =
  match el with
  | Some i when Dom.reasoned a.d i -> Hashtbl.replace a.justified kind ()
  | _ -> a.signals <- { rule; kind; strong; el; message; fix } :: a.signals

(* An element a count leaves out because its author gave a reason: the kind is justified. *)
let exempted a kind i =
  Dom.reasoned a.d i
  && begin
    Hashtbl.replace a.justified kind ();
    true
  end

let text a i =
  match a.texts.(i) with
  | Some t -> t
  | None ->
      let t = Text.squash (Dom.text a.d i) in
      a.texts.(i) <- Some t;
      t

let colors a s =
  match Hashtbl.find_opt a.colors s with
  | Some c -> c
  | None ->
      let c = Color.parse s in
      Hashtbl.replace a.colors s c;
      c

let words s = List.length (Text.words s)
let get a v i p = Styles.get a.c v i p
let phone = Styles.phone
let range n = List.init n Fun.id

(* HTML elements by interned tag: an integer compare, and a misspelt name fails at start-up. *)
let t_a = Tag.v "a"
let t_b = Tag.v "b"
let t_body = Tag.v "body"
let t_br = Tag.v "br"
let t_button = Tag.v "button"
let t_canvas = Tag.v "canvas"
let t_details = Tag.v "details"
let t_h1 = Tag.v "h1"
let t_h2 = Tag.v "h2"
let t_h3 = Tag.v "h3"
let t_header = Tag.v "header"
let t_i = Tag.v "i"
let t_img = Tag.v "img"
let t_li = Tag.v "li"
let t_main = Tag.v "main"
let t_meta = Tag.v "meta"
let t_output = Tag.v "output"
let t_p = Tag.v "p"
let t_script = Tag.v "script"
let t_section = Tag.v "section"
let t_source = Tag.v "source"
let t_strong = Tag.v "strong"
let t_template = Tag.v "template"
let t_time = Tag.v "time"
let t_video = Tag.v "video"

let heading a i =
  (not (Dom.foreign a.d i))
  &&
  let n = Dom.name a.d i in
  String.length n = 2 && n.[0] = 'h' && n.[1] >= '1' && n.[1] <= '6'

let classes a i =
  match a.class_lists.(i) with
  | Some l -> l
  | None ->
      let l =
        match Dom.attr a.d i "class" with
        | Some c -> List.map String.lowercase_ascii (Text.words c)
        | None -> []
      in
      a.class_lists.(i) <- Some l;
      l

(* Element children, scripts and templates aside. *)
let kids a i =
  match a.kid_lists.(i) with
  | Some l -> l
  | None ->
      let rec go k acc =
        if k < 0 then List.rev acc
        else
          go (Dom.next_sibling a.d k)
            (if Dom.is a.d k t_script || Dom.is a.d k t_template then acc else k :: acc)
      in
      let l = go (Dom.first_child a.d i) [] in
      a.kid_lists.(i) <- Some l;
      l

let prev_sibling a i =
  let p = Dom.parent a.d i in
  if p < 0 then -1
  else
    let rec go k prev = if k < 0 || k = i then prev else go (Dom.next_sibling a.d k) k in
    go (Dom.first_child a.d p) (-1)

let rec inside a i names =
  i >= 0
  && ((List.mem (Dom.name a.d i) names && not (Dom.foreign a.d i))
     || inside a (Dom.parent a.d i) names)

(* How a finding quotes an element's text: at most 40 characters. *)
let quote a i =
  let t = text a i in
  "\"" ^ (if Utf8.length t > 40 then Utf8.sub t 0 39 ^ "…" else t) ^ "\""

let scheme v = if Styles.dark v then " in the dark scheme" else ""

(* Code points, for emoji and arrows; invalid bytes pass as themselves. *)
let codepoints s =
  let n = String.length s in
  let rec go i acc =
    if i >= n then List.rev acc
    else
      let d = String.get_utf_8_uchar s i in
      go (i + Uchar.utf_decode_length d) (Uchar.to_int (Uchar.utf_decode_uchar d) :: acc)
  in
  go 0 []

let alnum = function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' -> true | _ -> false
let starts_word s k = k = 0 || not (alnum s.[k - 1])
let ends_word s k = k >= String.length s || not (alnum s.[k])

(* [lit] in [s] as whole words. *)
let has_words s lit =
  let rec from k =
    match Text.find ~from:k s lit with
    | None -> false
    | Some j -> (starts_word s j && ends_word s (j + String.length lit)) || from (j + 1)
  in
  from 0

let lower = String.lowercase_ascii

(* ── Colour: stock accents and violet gradients ── *)

let violet_gradient cols =
  let cols = List.filter (fun (c : Color.t) -> c.alpha > 0.) cols in
  let purple = List.length (List.filter Stock.purpleish cols) in
  let foreign =
    List.exists
      (fun c ->
        let h = Color.hue c in
        (not (Stock.purpleish c))
        && Color.chroma c >= 0.06
        && (not (h >= 200. && h < 270.))
        && not (h >= 330. || h < 20.))
      cols
  in
  purple > 0 && (not foreign) && List.length cols >= 2

let palette_check a =
  let rows = Hashtbl.create 64 in
  for i = 0 to a.n - 1 do
    if a.shown.(i) then
      List.iter
        (fun v ->
          let r = Styles.row a.c v i in
          let foreign = Dom.foreign a.d i in
          if r >= 0 && not (Hashtbl.mem rows (r, foreign)) then begin
            Hashtbl.replace rows (r, foreign) ();
            let get = get a v i in
            let bg = get Styles.Background_image in
            let gradient = Text.contains bg "gradient(" && violet_gradient (colors a bg) in
            if gradient && once a "violet gradient" then
              add a ~el:i ~strong:true palette "violet gradient"
                ~message:
                  (Printf.sprintf
                     "Violet gradient on %s%s: the most recognised generated-page colour move."
                     (Dom.label a.d i) (scheme v))
                ~fix:
                  "Use a flat, subject-derived colour, or a gradient that depicts something real \
                   (light, material, sky).";
            let sources =
              [ ("color", get Styles.Color); ("background-color", get Styles.Background_color) ]
              @ (if gradient then [] else [ ("background-image", bg) ])
              @ (if Value.px0 (get Styles.Border_left_width) > 0. then
                   [ ("border-color", get Styles.Border_left_color) ]
                 else [])
              @ [ ("box-shadow", get Styles.Box_shadow); ("text-shadow", get Styles.Text_shadow) ]
              @ if foreign then [ ("fill", get Styles.Fill); ("stroke", get Styles.Stroke) ] else []
            in
            List.iter
              (fun (prop, value) ->
                List.iter
                  (fun (c : Color.t) ->
                    if c.alpha > 0. then
                      match Stock.nearest Stock.accents c with
                      | Some s when once a ("accent " ^ s.name) ->
                          add a ~el:i ~strong:true palette "stock accent colour"
                            ~message:
                              (Printf.sprintf "%s (%s) is the stock generator accent; %s uses it%s."
                                 s.name prop (Dom.label a.d i) (scheme v))
                            ~fix:
                              "Derive the accent from the subject's own world and name its role in \
                               the brief."
                      | _ -> ())
                  (colors a value))
              sources
          end)
        a.variants
  done

(* ── Gradient text ── *)

(* [f] for the element's style in [v], judged once per distinct style: [f] reads its values only. *)
let by_row a rows v i f =
  let r = Styles.row a.c v i in
  r >= 0
  &&
  match Hashtbl.find_opt rows r with
  | Some x -> x
  | None ->
      let x = f () in
      Hashtbl.replace rows r x;
      x

let gradient_text_check a =
  let rows = Hashtbl.create 16 in
  for i = 0 to a.n - 1 do
    if a.shown.(i) then
      match
        List.find_opt
          (fun v ->
            by_row a rows v i (fun () ->
                Text.contains (get a v i Styles.Background_clip) "text"
                && Text.contains (get a v i Styles.Background_image) "gradient("
                && Value.clear (get a v i Styles.Text_fill_color)))
          a.variants
      with
      | Some _ when text a i <> "" ->
          add a ~el:i ~strong:true gradient_text "gradient text"
            ~message:
              (Printf.sprintf
                 "Gradient-filled text %s (background-clip: text): a top generated-page tell."
                 (quote a i))
            ~fix:"Carry emphasis with size, weight, position or a solid colour."
      | _ -> ()
  done

(* ── Counts across variants: the variant where most elements show a pattern ── *)

(* Elements showing a pattern in the variant with the most of them, in document order: [pred] reads
   the element's values only (judged once per distinct style), [also] anything else. *)
(* [extra]: a hit [pred] cannot see from the element's own row, judged for each element (its
   pseudo-elements: two elements styled alike may draw different ones). *)
let most a kind ?(also = fun _ _ -> true) ?(extra = fun _ _ -> false) pred =
  let rows = Hashtbl.create 16 in
  List.fold_left
    (fun best v ->
      let hits = ref [] in
      for i = a.n - 1 downto 0 do
        if
          a.shown.(i)
          && ((by_row a rows v i (fun () -> pred v i) && also v i) || extra v i)
          && not (exempted a kind i)
        then hits := i :: !hits
      done;
      if List.length !hits > List.length (snd best) then (v, !hits) else best)
    (phone, []) a.variants

let round a v i =
  let r = get a v i Styles.Border_radius_top_left in
  let _, _, w, h = Styles.box a.c v i in
  match (Value.percent r, Value.px r) with
  | Some p, _ -> p >= 40.
  | _, Some px -> px >= 300. || (w > 0. && h > 0. && px >= 0.4 *. Float.min w h)
  | _ -> false

(* An element's ::before and ::after, where they have a box: decoration drawn without markup. *)
let pseudos a v i =
  List.filter (fun k -> Styles.pseudo_rendered a.c v i k) [ Styles.Before; Styles.After ]

let pseudo_round a v i k =
  let r = Styles.pseudo_get a.c v i k Styles.Border_radius_top_left in
  let _, _, w, h = Styles.pseudo_box a.c v i k in
  match (Value.percent r, Value.px r) with
  | Some p, _ -> p >= 40.
  | _, Some px -> px >= 300. || (w > 0. && h > 0. && px >= 0.4 *. Float.min w h)
  | _ -> false

let glow_check a =
  let blurred b = match Value.blur b with Some b -> b >= 24. | None -> false in
  let v, orbs =
    most a "blur orbs"
      ~also:(fun v i ->
        round a v i || Text.contains (get a v i Styles.Background_image) "radial-gradient")
      ~extra:(fun v i ->
        List.exists
          (fun k ->
            blurred (Styles.pseudo_get a.c v i k Styles.Filter)
            && (pseudo_round a v i k
               || Text.contains
                    (Styles.pseudo_get a.c v i k Styles.Background_image)
                    "radial-gradient"))
          (pseudos a v i))
      (fun v i -> blurred (get a v i Styles.Filter))
  in
  (match orbs with
  | first :: _ :: _ ->
      add a ~el:first ~strong:true glow "blur orbs"
        ~message:
          (Printf.sprintf
             "%d heavily blurred decorative shapes (orbs, blobs)%s: stock generated atmosphere."
             (List.length orbs) (scheme v))
        ~fix:"Use a real subject image, a flat field or light that belongs to the object."
  | [ one ] -> add a ~el:one glow "blur orb"
  | [] -> ());
  let glowing value =
    List.exists
      (fun (s : Value.shadow) ->
        (not s.inset)
        && (match s.lengths with
          | x :: y :: blur :: _ -> x = 0. && y = 0. && blur >= 20.
          | _ -> false)
        && List.exists (fun c -> Color.chroma c > 0.1 && c.Color.alpha > 0.) s.colors)
      (Value.shadows value)
  in
  let v, glows =
    most a "coloured glows"
      ~also:(fun v i ->
        glowing (get a v i Styles.Box_shadow)
        ||
        (* Text shadows inherit: the element that sets one, not every child of it. *)
        let p = Dom.parent a.d i in
        p < 0 || not (String.equal (get a v i Styles.Text_shadow) (get a v p Styles.Text_shadow)))
      ~extra:(fun v i ->
        List.exists
          (fun k -> glowing (Styles.pseudo_get a.c v i k Styles.Box_shadow))
          (pseudos a v i))
      (fun v i -> glowing (get a v i Styles.Box_shadow) || glowing (get a v i Styles.Text_shadow))
  in
  match glows with
  | first :: _ :: _ :: _ ->
      add a ~el:first ~strong:true glow "coloured glows"
        ~message:
          (Printf.sprintf "Coloured zero-offset glows on %d elements%s: the neon-glow default."
             (List.length glows) (scheme v))
        ~fix:"Reserve glow for a light source; separate surfaces by tone instead."
  | first :: _ -> add a ~el:first glow "coloured glow"
  | [] -> ()

let glass_check a =
  let _, hits =
    most a "glassmorphism" (fun v i -> Value.blur (get a v i Styles.Backdrop_filter) <> None)
  in
  match hits with
  | first :: _ :: _ :: _ ->
      add a ~el:first ~strong:true glass "glassmorphism"
        ~message:
          (Printf.sprintf "Backdrop blur on %d separate elements: reflex glassmorphism."
             (List.length hits))
        ~fix:"Use solid surfaces; keep blur for the one layer that truly floats over content."
  | first :: _ -> add a ~el:first glass "backdrop blur"
  | [] -> ()

(* Tailwind's shadow-sm to shadow-2xl: offset-y, blur and spread of the first layer. *)
let tailwind_shadow value =
  List.exists
    (fun (s : Value.shadow) ->
      (match s.lengths with
        | [ 0.; y; b; sp ] ->
            List.mem (y, b, sp)
              [ (1., 3., 0.); (4., 6., -1.); (10., 15., -3.); (20., 25., -5.); (25., 50., -12.) ]
        | _ -> false)
      && List.exists (fun c -> Color.chroma c < 0.01 && c.Color.l < 0.1 && c.alpha > 0.) s.colors)
    (Value.shadows value)

let surfaces_check a =
  let _, hits = most a "stock shadow" (fun v i -> tailwind_shadow (get a v i Styles.Box_shadow)) in
  (match hits with
  | first :: _ :: _ :: _ ->
      add a ~el:first ~strong:true surfaces "stock shadow"
        ~message:
          (Printf.sprintf
             "Tailwind's default soft shadow on %d boxes: the uniform card-kit surface."
             (List.length hits))
        ~fix:"Vary shape and elevation by role; shadows only for layers that float."
  | first :: _ -> add a ~el:first surfaces "stock shadow"
  | [] -> ());
  (* Weak: one radius and shadow on many boxes, pills everywhere, a dot-grid backdrop. *)
  let same = Hashtbl.create 16 and pills = ref 0 in
  List.iter
    (fun i ->
      if a.shown.(i) && Styles.rendered a.c phone i then begin
        let get = get a phone i in
        let radius = get Styles.Border_radius_top_left and shadow = get Styles.Box_shadow in
        if (not (Value.none shadow)) && Value.px0 radius >= 8. then
          Hashtbl.replace same (radius, shadow)
            (1 + Option.value ~default:0 (Hashtbl.find_opt same (radius, shadow)));
        if (Dom.is a.d i t_a || Dom.is a.d i t_button) && Value.px0 radius >= 99. then incr pills;
        let size = Value.px0 (get Styles.Background_size) in
        if
          size > 0. && size <= 40.
          && Text.contains (get Styles.Background_image) "radial-gradient"
          && once a "dot grid"
        then add a ~el:i surfaces "dot-grid backdrop"
      end)
    (range a.n);
  if Hashtbl.fold (fun _ n m -> max n m) same 0 >= 8 then add a surfaces "uniform radius and shadow";
  if !pills >= 6 then add a surfaces "pills everywhere"

let stripes_check a =
  let _, hits =
    most a "side-stripe accent"
      ~also:(fun _ i ->
        not
          (List.mem (Dom.name a.d i)
             [ "blockquote"; "li"; "tr"; "td"; "th"; "ins"; "del"; "hr"; "q" ]))
      (fun v i ->
        let get = get a v i in
        let w = Value.px0 (get Styles.Border_left_width) in
        w >= 2. && w <= 8.
        && get Styles.Border_left_style <> "none"
        && (not (Value.clear (get Styles.Border_left_color)))
        && List.for_all
             (fun p -> Value.px0 (get p) = 0.)
             [ Styles.Border_top_width; Styles.Border_right_width; Styles.Border_bottom_width ]
        && ((not (Value.clear (get Styles.Background_color)))
           || Value.px0 (get Styles.Border_radius_top_left) > 0.
           || (not (Value.none (get Styles.Box_shadow)))
           || Value.px0 (get Styles.Padding_left) > 0.))
  in
  match hits with
  | first :: _ :: _ ->
      add a ~el:first ~strong:true stripes "side-stripe accent"
        ~message:
          (Printf.sprintf
             "Coloured left-border stripe on %d boxes: a strong generated-card fingerprint."
             (List.length hits))
        ~fix:
          "Separate items by tone, spacing or a meaningful marker; keep stripes for quotations, \
           timelines or diffs."
  | _ -> ()

(* ── Eyebrows ── *)

let eyebrow_class c =
  List.mem c
    [
      "eyebrow";
      "kicker";
      "overline";
      "pre-title";
      "pretitle";
      "tagline";
      "section-label";
      "label-top";
    ]

let all_caps t =
  let letters = ref 0 and upper = ref 0 in
  String.iter
    (fun c ->
      if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') then (
        incr letters;
        if c >= 'A' && c <= 'Z' then incr upper))
    t;
  !letters >= 3 && !upper = !letters && Utf8.uppercase t = t

(* A label restates its heading when they share a word of four letters or more. *)
let repeats label heading =
  let ws s =
    List.filter
      (fun w -> Utf8.length w >= 4)
      (String.split_on_char ' '
         (String.map
            (fun c -> if (c >= 'a' && c <= 'z') || Char.code c >= 128 then c else ' ')
            (Utf8.lowercase s)))
  in
  let h = ws heading in
  List.exists (fun w -> List.mem w h) (ws label)

let eyebrows_check a =
  for h = 0 to a.n - 1 do
    if a.shown.(h) && (Dom.is a.d h t_h1 || Dom.is a.d h t_h2 || Dom.is a.d h t_h3) then
      let e = prev_sibling a h in
      if
        e >= 0 && a.shown.(e)
        && List.mem (Dom.name a.d e) [ "p"; "span"; "div"; "small"; "strong"; "em"; "b" ]
        && not (Dom.foreign a.d e)
      then begin
        let t = text a e in
        if t <> "" && words t <= 9 && Utf8.length t <= 64 && List.length (kids a e) <= 3 then begin
          let get = get a phone e in
          let size = Value.px0 (get Styles.Font_size) in
          let upper = get Styles.Text_transform = "uppercase" || all_caps t in
          let tracked = size > 0. && Value.px0 (get Styles.Letter_spacing) /. size >= 0.05 in
          let small = size > 0. && size <= 15. in
          if (upper && (tracked || small)) || List.exists eyebrow_class (classes a e) then
            if
              String.exists (fun c -> (c >= '0' && c <= '9') || c = '%' || c = '$') t
              || Text.contains t "€" || Text.contains t "£" || Text.contains t "¥"
            then
              if not (repeats t (text a h)) then add a ~el:e eyebrows "label above heading"
              else
                add a ~el:e ~strong:true eyebrows "eyebrow labels"
                  ~message:
                    (Printf.sprintf
                       "Eyebrow %s above heading %s: a small tracked label restating the heading."
                       (quote a e) (quote a h))
                  ~fix:"Delete it, or merge its information into the heading."
            else
              add a ~el:e ~strong:true eyebrows "eyebrow labels"
                ~message:
                  (Printf.sprintf
                     "Eyebrow %s above heading %s: a small tracked label framing the heading."
                     (quote a e) (quote a h))
                ~fix:
                  "Delete it, or merge its information into the heading. Keep a label only for \
                   time, step, price or status."
        end
      end
  done

(* ── Typography ── *)

let family a v i = Stock.first_family (get a v i Styles.Font_family)

(* Visually hidden helpers (screen-reader text) are not part of what a heading shows. *)
let visually_hidden a i =
  List.exists (fun c -> c = "sr-only" || c = "visually-hidden") (classes a i)
  ||
  (* Absolute and clipped to a pixel, as sr-only does. *)
  let _, _, w, h = Styles.box a.c phone i in
  Styles.rendered a.c phone i && get a phone i Styles.Position = "absolute" && (w <= 1. || h <= 1.)

let type_check a =
  let first p = List.find_opt p (range a.n) in
  match
    (first (fun i -> Dom.is a.d i t_body), first (fun i -> a.shown.(i) && Dom.is a.d i t_h1))
  with
  | Some body, Some h1 ->
      let fb = family a phone body and fh = family a phone h1 in
      if
        fb = fh && Stock.generic_sans fb
        && not
             (List.exists
                (fun i ->
                  a.shown.(i) && heading a i && Styles.rendered a.c phone i
                  && family a phone i <> fb)
                (range a.n))
      then
        add a ~el:h1 ~strong:true type_ "one stock sans"
          ~message:
            (Printf.sprintf
               "%s sets both the display headline and the body: the one-sans generator default."
               (Text.quote fb))
          ~fix:
            "Give display a typeface chosen for this subject; keep a readable text face for copy.";
      if Stock.display fh then add a ~el:h1 type_ "display roster face";
      List.iter
        (fun h ->
          if a.shown.(h) && (Dom.is a.d h t_h1 || Dom.is a.d h t_h2) && Styles.rendered a.c phone h
          then begin
            let ks = kids a h in
            let hidden = List.filter (visually_hidden a) ks in
            let shown_words =
              words (text a h) - List.fold_left (fun n k -> n + words (text a k)) 0 hidden
            in
            if shown_words >= 4 then
              List.iter
                (fun k ->
                  let t = text a k in
                  if
                    t <> ""
                    && words t <= 2
                    && (not (Dom.is a.d k t_br))
                    && (not (List.mem k hidden))
                    && Styles.rendered a.c phone k
                  then begin
                    let g p = get a phone k p and gh p = get a phone h p in
                    let italic =
                      g Styles.Font_style = "italic" && gh Styles.Font_style <> "italic"
                    in
                    let face = family a phone k <> family a phone h in
                    let gradient = Text.contains (g Styles.Background_clip) "text" in
                    let color = g Styles.Color <> gh Styles.Color in
                    if (italic && face) || gradient then
                      add a ~el:k ~strong:true type_ "accent word"
                        ~message:
                          (Printf.sprintf
                             "Accent word %s styled apart inside heading %s: the italic-serif or \
                              gradient word formula."
                             (quote a k) (quote a h))
                        ~fix:
                          "Use one face and one colour for the headline; let the words carry the \
                           emphasis."
                    else if italic || face || color then add a ~el:k type_ "accent word"
                  end)
                ks
          end)
        (range a.n)
  | _ -> ()

(* ── Emoji ── *)

let emoji_cp r =
  (r >= 0x1F300 && r <= 0x1F64F)
  || (r >= 0x1F680 && r <= 0x1F6FF)
  || (r >= 0x1F900 && r <= 0x1F9FF)
  || (r >= 0x1FA70 && r <= 0x1FAFF)
  || (r >= 0x1F1E6 && r <= 0x1F1FF)
  || (r >= 0x2648 && r <= 0x2653)
  || List.mem r
       [
         0x231A;
         0x231B;
         0x23E9;
         0x23EA;
         0x23EB;
         0x23EC;
         0x23F0;
         0x23F3;
         0x25FD;
         0x25FE;
         0x2614;
         0x2615;
         0x267F;
         0x2693;
         0x26A1;
         0x26AA;
         0x26AB;
         0x26BD;
         0x26BE;
         0x26C4;
         0x26C5;
         0x26CE;
         0x26D4;
         0x26EA;
         0x26F2;
         0x26F3;
         0x26F5;
         0x26FA;
         0x26FD;
         0x2705;
         0x270A;
         0x270B;
         0x2728;
         0x274C;
         0x274E;
         0x2753;
         0x2754;
         0x2755;
         0x2757;
         0x2795;
         0x2796;
         0x2797;
         0x27B0;
         0x27BF;
         0x2B1B;
         0x2B1C;
         0x2B50;
         0x2B55;
       ]

(* The first emoji: one by itself, or a symbol followed by the emoji presentation selector. *)
let find_emoji cps =
  let rec go = function
    | r :: _ when emoji_cp r -> Some r
    | r :: 0xFE0F :: _ when r > 0xFF -> Some r
    | _ :: rest -> go rest
    | [] -> None
  in
  go cps

let utf8 r =
  let b = Buffer.create 4 in
  Buffer.add_utf_8_uchar b (Uchar.of_int r);
  Buffer.contents b

(* Every emoji is three or four bytes in UTF-8, the first 0xE2 or above. *)
let may_have_emoji t = String.exists (fun c -> c >= '\xe2') t

let emoji_check a =
  for i = 0 to a.n - 1 do
    if a.shown.(i) && not (Dom.foreign a.d i) then
      match Dom.name a.d i with
      | "li" when may_have_emoji (text a i) -> (
          let cps = codepoints (text a i) in
          match find_emoji (List.filteri (fun k _ -> k < 3) cps) with
          | Some r ->
              add a ~el:i ~strong:true emoji "emoji as interface"
                ~message:
                  (Printf.sprintf "Emoji %s used as a list bullet in %s." (utf8 r) (quote a i))
                ~fix:"Use typographic bullets, numbers or a real glyph that names the item."
          | None -> ())
      | ( "h1" | "h2" | "h3" | "h4" | "h5" | "h6" | "button" | "summary" | "label" | "legend" | "th"
        | "dt" | "a" ) as n
        when may_have_emoji (text a i) && (n <> "a" || words (text a i) <= 8) -> (
          match find_emoji (codepoints (text a i)) with
          | Some r ->
              add a ~el:i ~strong:true emoji "emoji as interface"
                ~message:
                  (if r = 0x2728 then
                     Printf.sprintf "Sparkle ✨ in <%s> %s: the generic 'AI, new' glyph." n
                       (quote a i)
                   else
                     Printf.sprintf
                       "Emoji %s in <%s> %s: emoji as interface decoration reads as generated."
                       (utf8 r) n (quote a i))
                ~fix:"Remove it, or use a purpose-made glyph that names the thing."
          | None -> ())
      | _ -> ()
  done

(* ── The hero formula ── *)

let badge_text t =
  let t = lower t in
  let pre p = String.starts_with ~prefix:p t in
  pre "✨"
  || (pre "new" && ends_word t 3)
  || pre "introducing" || pre "now with" || pre "now live" || pre "now available"
  || (pre "beta" && ends_word t 4)
  || pre "announcing" || pre "launching"
  || (String.length t >= 2 && t.[0] = 'v' && t.[1] >= '0' && t.[1] <= '9')

let pill a v i =
  let r = get a v i Styles.Border_radius_top_left in
  let _, _, _, h = Styles.box a.c v i in
  match (Value.percent r, Value.px r) with
  | Some p, _ -> p >= 40.
  | _, Some px -> px >= 100. || (h > 0. && px >= 0.45 *. h)
  | _ -> false

let framed a v i =
  Value.px0 (get a v i Styles.Border_left_width) > 0.
  || (not (Value.clear (get a v i Styles.Background_color)))
  || not (Value.none (get a v i Styles.Background_image))

let hero_check a =
  match List.find_opt (fun i -> a.shown.(i) && Dom.is a.d i t_h1) (range a.n) with
  | None -> ()
  | Some h1 ->
      let rec climb p =
        let up = Dom.parent a.d p in
        if
          up < 0 || Dom.is a.d p t_section || Dom.is a.d p t_header || Dom.is a.d up t_main
          || Dom.is a.d up t_body
        then p
        else climb up
      in
      let top = if Dom.parent a.d h1 < 0 then h1 else climb (Dom.parent a.d h1) in
      let badge = ref None and actions = ref 0 in
      for n = top to Dom.last a.d top do
        if a.shown.(n) && Styles.rendered a.c phone n && not (Dom.foreign a.d n) then
          if n < h1 then
            (* Not the h1's own wrappers: their text holds the headline. *)
            begin if
              !badge = None
              && Dom.last a.d n < h1
              && not (List.mem (Dom.name a.d n) [ "a"; "img"; "svg" ])
            then
              let t = text a n in
              if t <> "" && words t <= 7 && List.length (kids a n) <= 3 then
                let pill = pill a phone n and framed = framed a phone n in
                let named =
                  List.exists
                    (fun c ->
                      List.exists (fun k -> Text.contains c k) [ "badge"; "pill"; "chip"; "tag" ])
                    (classes a n)
                in
                if (pill && framed) || (badge_text t && (pill || framed || named)) then
                  badge := Some n
            end
          else if n > Dom.last a.d h1 && (Dom.is a.d n t_a || Dom.is a.d n t_button) then
            incr actions
      done;
      Option.iter
        (fun b ->
          add a ~el:b ~strong:true hero "hero badge"
            ~message:
              (Printf.sprintf
                 "Pill badge %s above the hero headline: the stock 'New, Introducing' chip."
                 (quote a b))
            ~fix:
              "Delete it unless it states a real, current, dated status; then make it plain text.")
        !badge;
      let centered = get a phone h1 Styles.Text_align = "center" in
      if centered && !actions >= 2 && !badge <> None then
        add a ~el:h1 ~strong:true hero "centred hero formula"
          ~message:"Centred hero formula: badge, centred headline, subline and paired buttons."
          ~fix:
            "Lead with the product, object or action; compose the hero around what this subject \
             needs."
      else if centered then add a ~el:h1 hero "centred hero"

(* ── Repeated grids: icon cards, stat strips, numbered cards ── *)

let shape a i =
  Dom.name a.d i ^ "."
  ^ String.concat "." (List.sort compare (classes a i))
  ^ ">"
  ^ String.concat "," (List.map (Dom.name a.d) (kids a i))

let leading_icon a i =
  match kids a i with
  | first :: rest when rest <> [] ->
      let rec down e depth =
        match kids a e with
        | [ only ] when depth < 2 && text a e = "" -> down only (depth + 1)
        | _ -> e
      in
      let e = down first 0 in
      let icon =
        List.mem (Dom.name a.d e) [ "svg"; "img"; "i" ]
        || List.exists (fun c -> Text.contains c "icon") (classes a e)
      in
      icon
      && (text a first = "" || Dom.is a.d first t_i)
      && List.exists (fun k -> heading a k || Dom.is a.d k t_strong || Dom.is a.d k t_b) rest
  | _ -> false

(* A figure as stat strips show them: 10k+, 99.9%, 24/7, ~3x, 1,200. *)
let stat_number t =
  let n = String.length t in
  let k = ref 0 in
  if !k < n && String.contains "~<>+" t.[!k] then incr k else if Text.at t !k "≈" then k := !k + 3;
  if !k >= n || not (t.[!k] >= '0' && t.[!k] <= '9') then false
  else begin
    while !k < n && ((t.[!k] >= '0' && t.[!k] <= '9') || t.[!k] = '.' || t.[!k] = ',') do
      incr k
    done;
    if !k < n && t.[!k] = ' ' then incr k;
    (match
       List.find_opt (Text.at t !k)
         [ "min"; "ms"; "/7"; "/5"; "×"; "%"; "+"; "x"; "k"; "K"; "M"; "B"; "h"; "s" ]
     with
    | Some s -> k := !k + String.length s
    | None -> ());
    if !k < n && t.[!k] = '+' then incr k;
    !k = n
  end

let card_like a g =
  List.for_all
    (fun k ->
      let get = get a phone k in
      ((not (Value.clear (get Styles.Background_color)))
      || (not (Value.none (get Styles.Box_shadow)))
      || Value.px0 (get Styles.Border_left_width) > 0.
      || Value.px0 (get Styles.Border_top_width) > 0.
      || Value.px0 (get Styles.Border_radius_top_left) >= 6.)
      && List.exists (heading a) (List.init (Dom.last a.d k - k) (fun j -> k + 1 + j)))
    g

let grids_check a =
  for p = 0 to a.n - 1 do
    if
      a.shown.(p)
      && (not (Dom.foreign a.d p))
      && not (List.mem (Dom.name a.d p) [ "nav"; "table"; "tbody"; "select"; "form" ])
    then begin
      let ks = List.filter (fun k -> a.shown.(k)) (kids a p) in
      let total = List.length ks in
      if total >= 3 then begin
        let groups = Hashtbl.create 4 and order = ref [] in
        List.iter
          (fun k ->
            let s = shape a k in
            match Hashtbl.find_opt groups s with
            | Some l -> Hashtbl.replace groups s (k :: l)
            | None ->
                order := s :: !order;
                Hashtbl.replace groups s [ k ])
          ks;
        List.iter
          (fun s ->
            let g = List.rev (Hashtbl.find groups s) in
            let size = List.length g in
            if size >= 3 && size * 4 >= total * 3 then
              if List.for_all (leading_icon a) g then
                add a ~el:p ~strong:true cards icon_cards
                  ~message:
                    (Printf.sprintf
                       "%d identical icon-topped cards (icon, heading, text) in one row: the stock \
                        feature grid."
                       size)
                  ~fix:
                    "Lay out by content weight: a lead item, a comparison table, a sequence or a \
                     list. Equal cards only for true peers."
              else
                (* Every card's figure, or none as soon as one card has none. *)
                let figure k =
                  List.find_map
                    (fun e ->
                      let t = text a e in
                      if
                        Dom.first_child a.d e < 0
                        && String.length t <= 12
                        && stat_number t
                        && (not (Dom.is a.d e t_output))
                        && (not (Dom.is a.d e t_time))
                        && text a k <> t
                      then Some t
                      else None)
                    (List.init (Dom.last a.d k - k + 1) (fun j -> k + j))
                in
                let rec all acc = function
                  | [] -> Some (List.rev acc)
                  | k :: rest -> (
                      match figure k with Some t -> all (t :: acc) rest | None -> None)
                in
                match all [] g with
                | Some figures when not (inside a p [ "form"; "fieldset"; "output"; "table"; "dl" ])
                  -> begin
                    let round =
                      List.length
                        (List.filter
                           (fun t ->
                             String.exists (fun c -> String.contains "+%kKMB" c) t
                             || String.ends_with ~suffix:"000" (Text.replace_all t ~sub:"," ~by:"")
                             || String.starts_with ~prefix:"99.9" t)
                           figures)
                    in
                    if round >= 2 then
                      add a ~el:p ~strong:true stats stat_strip
                        ~message:
                          (Printf.sprintf "Stat strip of %d big round numbers with small labels."
                             size)
                        ~fix:
                          "Show sourced numbers where they prove a specific claim, next to their \
                           source."
                    else add a ~el:p stats "number strip"
                  end
                | _ ->
                    if
                      List.for_all2
                        (fun k j ->
                          String.starts_with ~prefix:(Printf.sprintf "0%d" (j + 1)) (text a k))
                        g (List.init size Fun.id)
                    then add a ~el:p cards "01, 02, 03 markers"
                    else if card_like a g then add a ~el:p cards "equal card grid")
          (List.rev !order)
      end
    end
  done

(* ── Motion: scroll reveals ── *)

let reveal_class c =
  String.starts_with ~prefix:"motion-safe:animate-" c
  || List.mem
       (Text.replace_all c ~sub:"-" ~by:"")
       [
         "reveal";
         "fadeup";
         "fadein";
         "fadeinup";
         "animateonscroll";
         "animatein";
         "animatefade";
         "slideup";
         "aos";
         "scrollreveal";
         "jsreveal";
       ]

let motion_check a =
  let rows = Hashtbl.create 16 in
  let reveal =
    List.filter
      (fun i ->
        a.shown.(i)
        && (not (exempted a "uniform reveal" i))
        && (List.exists (Dom.has a.d i) [ "data-aos"; "data-sal"; "data-animate"; "data-reveal" ]
           || List.exists reveal_class (classes a i)
           || (not (heading a i))
              && by_row a rows phone i (fun () ->
                  List.exists
                    (fun name ->
                      match Styles.animation a.c name with
                      | Some x -> x.starts_hidden
                      | None -> false)
                    (List.map String.trim
                       (String.split_on_char ',' (get a phone i Styles.Animation_name))))))
      (range a.n)
  in
  (* Cards and buttons that rise on hover, six or more: weak alone, part of the combination. *)
  (match Styles.hover_lifted a.c with
  | n, Some first when n >= 6 && not (exempted a "hover lift" first) ->
      add a ~el:first motion "hover lift everywhere"
  | _ -> ());
  match reveal with
  | first :: _ :: _ :: _ :: _ ->
      add a ~el:first ~strong:true motion "uniform reveal"
        ~message:
          (Printf.sprintf "Scroll-reveal on %d blocks: the uniform fade-and-rise default."
             (List.length reveal))
        ~fix:
          "Spend motion on one orchestrated moment tied to the concept and on feedback for \
           interaction."
  | first :: _ -> add a ~el:first motion "reveal hook"
  | [] -> ()

(* ── Arrows and separators ── *)

let arrow_cps = [ 0x2192; 0x2197; 0x279C; 0x27F6; 0x2794; 0xBB; 0x203A; 0x2198 ]

let arrows_check a =
  let total = ref 0 and arrowed = ref [] in
  for i = 0 to a.n - 1 do
    if a.shown.(i) && (Dom.is a.d i t_a || Dom.is a.d i t_button) then begin
      let p = Dom.parent a.d i in
      let prose =
        p >= 0 && (Dom.is a.d p t_p || Dom.is a.d p t_li) && words (text a p) > words (text a i) + 3
      in
      let t = text a i in
      if (not prose) && t <> "" then begin
        incr total;
        (* An arrow drawn by ::after counts as one typed at the end. *)
        let drawn =
          match Styles.pseudo_get a.c phone i Styles.After Styles.Content with
          | c when String.length c >= 2 && c.[0] = '"' && c.[String.length c - 1] = '"' ->
              String.trim (String.sub c 1 (String.length c - 2))
          | _ -> ""
        in
        match List.rev (codepoints (t ^ drawn)) with
        | last :: _ when List.mem last arrow_cps ->
            let outside =
              Dom.attr a.d i "target" = Some "_blank"
              || String.starts_with ~prefix:"http"
                   (Option.value ~default:"" (Dom.attr a.d i "href"))
            in
            if not (last = 0x2197 && outside) then arrowed := i :: !arrowed
        | _ -> ()
      end
    end
  done;
  let arrowed = List.rev !arrowed in
  let n = List.length arrowed in
  match arrowed with
  | first :: _ when !total >= 4 && n >= 3 && n * 2 >= !total ->
      add a ~el:first ~strong:true arrows "arrow on every action"
        ~message:
          (Printf.sprintf
             "%d of %d buttons and links end in an arrow glyph: the appended-arrow default." n
             !total)
        ~fix:"Keep an arrow only where it states a direction (external, next step, scroll)."
  | first :: _ :: _ -> add a ~el:first arrows "appended arrows"
  | _ -> ()

let count_sub s sub =
  let rec go k n =
    match Text.find ~from:k s sub with Some j -> go (j + String.length sub) (n + 1) | None -> n
  in
  go 0 0

let chrome_check a =
  let meta =
    List.filter
      (fun i ->
        a.shown.(i)
        && List.exists
             (function
               | Lfm_html.Html.Text s -> Text.contains s " · " || Text.contains s " • " | _ -> false)
             (Dom.children a.d i)
        && count_sub (text a i) "·" + count_sub (text a i) "•" >= 2)
      (range a.n)
  in
  (match meta with
  | first :: _ :: _ :: _ :: _ ->
      add a ~el:first ~strong:true chrome "middot meta strings"
        ~message:
          (Printf.sprintf "%d 'A · B · C' meta strings: template chrome repeated across %s."
             (List.length meta) (Ctx.this a.c))
        ~fix:"Write the information as a sentence, a labelled value or a list."
  | first :: _ :: _ -> add a ~el:first chrome "middot meta strings"
  | _ -> ());
  (* Fake window controls: red, yellow and green dots, in that order. *)
  for p = 0 to a.n - 1 do
    if a.shown.(p) then
      match kids a p with
      | k1 :: k2 :: k3 :: _ when List.for_all (fun k -> a.shown.(k)) [ k1; k2; k3 ] ->
          let dots = [ k1; k2; k3 ] in
          let hues =
            List.for_all2
              (fun k set ->
                List.exists
                  (fun c -> Stock.nearest ~limit:0.04 set c <> None)
                  (colors a (get a phone k Styles.Background_color)))
              dots Stock.window_controls
          in
          let named =
            List.exists
              (fun c ->
                List.mem
                  (Text.replace_all c ~sub:"-" ~by:"")
                  [ "windowdots"; "windowcontrols"; "trafficlights"; "browserdots" ])
              (classes a p)
          in
          if
            hues
            || (named && List.for_all (fun k -> text a k = "" && Dom.first_child a.d k < 0) dots)
          then
            add a ~el:p ~strong:true chrome "fake window chrome"
              ~message:
                "Fake window dots (red, yellow, green): mock browser chrome around a product image."
              ~fix:"Show the real interface or object at true scale, without fake frames."
      | _ -> ()
  done

(* ── Monospace microcopy ── *)

let code_context =
  [
    "code";
    "pre";
    "kbd";
    "samp";
    "var";
    "output";
    "time";
    "data";
    "td";
    "th";
    "input";
    "select";
    "textarea";
    "svg";
    "button";
    "label";
  ]

let mono_check a =
  let rows = Hashtbl.create 16 in
  (* A monospace face the concept declares for a role is a decision, not a default. *)
  let declared =
    match (Ctx.page a.c).concept with
    | Some c -> List.concat_map Concept_rules.families c.families
    | None -> []
  in
  let hits =
    List.filter
      (fun i ->
        a.shown.(i)
        && by_row a rows phone i (fun () ->
            let f = family a phone i in
            Stock.mono f && not (List.mem (Stock.family f) declared))
        && (not (inside a i [ "footer" ]))
        && (not (inside a i code_context))
        && (let own =
              String.concat ""
                (List.filter_map
                   (function Lfm_html.Html.Text s -> Some s | _ -> None)
                   (Dom.children a.d i))
            in
            let letters = ref 0 in
            String.iter
              (fun c -> if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') then incr letters)
              own;
            !letters >= 3)
        && not (exempted a "monospace microcopy" i))
      (range a.n)
  in
  match hits with
  | first :: _ when List.length hits >= 8 ->
      add a ~el:first ~strong:true mono "monospace microcopy"
        ~message:
          (Printf.sprintf
             "Monospace on %d labels and captions that are not code: the console microcopy default."
             (List.length hits))
        ~fix:
          "Set labels in the text face (tabular figures for numbers); keep mono for code and \
           technical values."
  | first :: _ when List.length hits >= 3 -> add a ~el:first mono "monospace microcopy"
  | _ -> ()

(* ── Proof furniture ── *)

let proof_nouns =
  [ "teams"; "companies"; "users"; "founders"; "creators"; "businesses"; "customers"; "developers" ]

let proof_claim t =
  let t = lower t in
  List.exists (has_words t)
    [
      "trusted by";
      "loved by";
      "used by";
      "chosen by";
      "as seen on";
      "as seen in";
      "as featured on";
      "as featured in";
    ]
  ||
  let n = String.length t in
  let rec from k =
    match Text.find ~from:k t "join" with
    | None -> false
    | Some j when not (starts_word t j) -> from (j + 1)
    | Some j ->
        let k = ref (j + 4) in
        if Text.at t !k "ed" then k := !k + 2;
        if !k < n && t.[!k] = ' ' then begin
          incr k;
          if Text.at t !k "over " then k := !k + 5
          else if Text.at t !k "more than " then k := !k + 10;
          let s = !k in
          while !k < n && ((t.[!k] >= '0' && t.[!k] <= '9') || t.[!k] = ',' || t.[!k] = '.') do
            incr k
          done;
          let digits = String.exists (fun c -> c >= '0' && c <= '9') (String.sub t s (!k - s)) in
          List.iter (fun c -> if !k < n && t.[!k] = c then incr k) [ ' '; 'k'; '+'; ' ' ];
          digits
          && List.exists (fun w -> Text.at t !k w && ends_word t (!k + String.length w)) proof_nouns
          || from (j + 1)
        end
        else from (j + 1)
  in
  from 0

let proof_check a =
  let urls = Hashtbl.create 16 in
  for i = 0 to a.n - 1 do
    if not (Dom.in_template a.d i) then begin
      (* Stand-in images: placeholder services and stock hosts, in markup or a CSS background. *)
      let refs =
        if Dom.is a.d i t_img || Dom.is a.d i t_source then
          String.concat " "
            (List.filter
               (fun s -> not (String.starts_with ~prefix:"data:" (lower s)))
               (List.filter_map (Dom.attr a.d i) [ "src"; "srcset" ]))
        else ""
      in
      let refs =
        if
          a.shown.(i)
          && by_row a urls phone i (fun () ->
              Text.contains (get a phone i Styles.Background_image) "url(")
        then refs ^ " " ^ get a phone i Styles.Background_image
        else refs
      in
      (match if refs = "" then None else Stock.stand_in_host refs with
      | Some host when once a "stand-in media" ->
          add a ~el:i ~strong:true proof "placeholder people or images"
            ~message:
              (Printf.sprintf
                 "Image from %s on %s: stand-in faces and stock photos read as fabricated proof."
                 host (Dom.label a.d i))
            ~fix:"Use real, permitted photos of the actual people and product, or no image."
      | _ -> ());
      if Dom.is a.d i t_img && a.shown.(i) && not (Dom.reasoned a.d i) then begin
        let rec tilted p =
          p >= 0
          && (not (Dom.is a.d p t_section || Dom.is a.d p t_main))
          &&
          let t = lower (get a phone p Styles.Transform) in
          List.exists (Text.contains t) [ "rotatex"; "rotatey"; "perspective"; "matrix3d" ]
          || tilted (Dom.parent a.d p)
        in
        if tilted i && once a "tilted mockup" then add a ~el:i proof "tilted product mockup"
      end;
      if
        a.shown.(i)
        && List.mem (Dom.name a.d i) [ "h2"; "h3"; "p"; "span"; "div"; "strong" ]
        && (not (Dom.foreign a.d i))
        && List.length (kids a i) <= 4
      then begin
        let t = text a i in
        if String.length t <= 160 then begin
          if words t <= 14 && proof_claim t && once a "proof" then
            add a ~el:i ~strong:true proof proof_furniture
              ~message:
                (Printf.sprintf "Generic proof claim %s: stock 'trusted by' furniture." (quote a i))
              ~fix:"Show verifiable proof beside the claim it supports, or remove it.";
          if
            List.mem (lower t) [ "most popular"; "best value"; "recommended"; "popular" ]
            && once a "popular"
          then add a ~el:i proof "'most popular' badge"
        end
      end
    end
  done

(* ── Stock sections ── *)

let steps =
  List.concat_map
    (fun n -> List.map (fun m -> Printf.sprintf "in %s %ssteps" n m) [ ""; "easy "; "simple " ])
    [ "three"; "3"; "four"; "4" ]

let testimonial_phrases =
  List.concat_map
    (fun who ->
      List.concat_map
        (fun verb -> [ "what " ^ who ^ " " ^ verb; "what our " ^ who ^ " " ^ verb ])
        [ "say"; "think" ])
    [ "customers"; "clients"; "people"; "users" ]

let sections_check a =
  let found = Hashtbl.create 8 and details = ref 0 in
  let mark k = Hashtbl.replace found k () in
  for i = 0 to a.n - 1 do
    if a.shown.(i) then begin
      if Dom.is a.d i t_details then incr details;
      if heading a i then begin
        let t = lower (text a i) in
        let has = Text.contains t in
        if has "how it works" || has "so funktioniert" || List.exists has steps then
          mark "how it works"
        else if
          has "testimonial" || has "kundenstimmen" || has "loved by"
          || List.exists has testimonial_phrases
        then mark "testimonials"
        else if
          List.exists
            (fun p -> String.starts_with ~prefix:p t)
            [ "pricing"; "plans"; "choose your plan"; "preise" ]
        then mark "pricing tiers"
        else if has_words t "faq" || has "frequently asked" || has "häufige fragen" then mark "FAQ"
        else if proof_claim t then mark "logo strip"
      end
    end
  done;
  if !details >= 4 then mark "FAQ";
  List.iter
    (fun s ->
      if s.kind = icon_cards then mark "feature grid"
      else if s.kind = proof_furniture then mark "logo strip"
      else if s.kind = stat_strip then mark "stat strip")
    a.signals;
  let list = List.sort compare (Hashtbl.fold (fun k () l -> k :: l) found []) in
  if List.length list >= 4 then
    add a ~strong:true sections "stock section order"
      ~message:("Stock landing-page sections present: " ^ String.concat ", " list ^ ".")
      ~fix:"Keep a section only when it makes its own claim or does its own job for this offer."
  else if List.length list = 3 then add a sections "stock sections"

(* ── Grey body text on dark grounds (weak) ── *)

let contrast_check a =
  List.iter
    (fun (v : Styles.variant) ->
      if match v with Styles.Screen { viewport = Phone; _ } -> true | _ -> false then
        List.iter
          (fun p ->
            if a.shown.(p) && Dom.is a.d p t_p && Styles.rendered a.c v p && words (text a p) >= 8
            then
              (* The first opaque colour behind it; gradients and images are unknowable here. *)
              let rec backdrop e =
                if e < 0 then None
                else if not (Value.none (get a v e Styles.Background_image)) then None
                else
                  match colors a (get a v e Styles.Background_color) with
                  | c :: _ when c.alpha > 0.95 -> Some c
                  | _ -> backdrop (Dom.parent a.d e)
              in
              match (backdrop p, colors a (get a v p Styles.Color)) with
              | Some bg, fg :: _ when bg.l <= 0.35 ->
                  let fg = if fg.alpha < 1. then Color.over fg bg else fg in
                  if Color.contrast fg bg < 7. && once a "grey body" then
                    add a ~el:p defaults "grey body text on dark"
              | _ -> ())
          (range a.n))
    a.variants

(* ── Component kit tokens ── *)

let kit_check a =
  let found =
    List.sort_uniq compare (List.filter Stock.kit_token (List.map snd (Styles.custom a.c)))
  in
  let root = if a.n > 0 then Some 0 else None in
  if List.length found >= 4 then
    add a ?el:root ~strong:true kit "untouched component kit"
      ~message:
        (Printf.sprintf
           "%d theme tokens still hold the component kit's default values (shadcn/ui): the kit was \
            never themed."
           (List.length found))
      ~fix:"Set the tokens from the concept's palette, type and form; the kit's structure may stay."
  else if List.length found >= 2 then add a ?el:root kit "default kit tokens"

(* ── No imagery at all (weak) ── *)

let imagery a =
  List.exists
    (fun i ->
      Dom.is a.d i t_meta
      && List.mem
           (lower
              (Option.value ~default:"" (Dom.attr a.d i "property")
              ^ Option.value ~default:"" (Dom.attr a.d i "name")))
           [ "og:image"; "twitter:image" ]
      || a.shown.(i)
         && (Dom.is a.d i t_img || Dom.is a.d i t_video || Dom.is a.d i t_canvas
            || (Dom.foreign a.d i
                && Dom.name a.d i = "svg"
                && (let p = Dom.parent a.d i in
                    p < 0 || not (Dom.foreign a.d p))
                && not (Styles.available a.c)
               ||
               let _, _, w, _ = Styles.box a.c phone i in
               w >= 64.)
            || Text.contains (get a phone i Styles.Background_image) "url("))
    (range a.n)

(* ── The page's facts ── *)

type facts = { signals : signal list; justified : int }

let analyse c =
  let d = Ctx.dom c in
  let n = Dom.length d in
  let shown =
    Array.init n (fun i ->
        (not (Dom.in_template d i))
        && (not (Dom.closed d i))
        && List.exists (fun v -> Styles.rendered c v i) (Styles.variants c))
  in
  let same v k =
    let rec go i = i >= n || (Styles.row c v i = Styles.row c k i && go (i + 1)) in
    go 0
  in
  let variants =
    List.rev
      (List.fold_left
         (fun kept v -> if List.exists (same v) kept then kept else v :: kept)
         [] (Styles.variants c))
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
      colors = Hashtbl.create 64;
    }
  in
  palette_check a;
  gradient_text_check a;
  glow_check a;
  eyebrows_check a;
  type_check a;
  emoji_check a;
  hero_check a;
  grids_check a;
  stripes_check a;
  glass_check a;
  surfaces_check a;
  motion_check a;
  arrows_check a;
  chrome_check a;
  mono_check a;
  proof_check a;
  sections_check a;
  contrast_check a;
  kit_check a;
  (* A page without any image, video, canvas or drawing is a default only with others:
     deliberately typographic pages stay quiet alone. *)
  if not (imagery a) then add a defaults "imageless page";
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
       "<style>.o{width:300px;height:300px;border-radius:50%;filter:blur(80px);background:#0af}</style><div \
        class=o></div><div class=o></div>"
       "design.glow" "2 heavily blurred"
  && quiet
       "<style>.o{width:300px;height:300px;filter:blur(80px)}</style><div class=o></div><div \
        class=o></div>"
       "design.glow"
  && says "<style>.g{box-shadow:0 0 30px #22d3ee}</style><p class=g>a<p class=g>b<p class=g>c"
       "design.glow" "glows on 3 elements"
  && quiet "<style>body{text-shadow:0 0 30px #22d3ee}</style><p>a<p>b<p>c" "design.glow"

let%test "glass, stock shadows and side stripes count elements, not rules" =
  says
    "<style>.a{backdrop-filter:blur(8px)}</style><div class=a>1</div><div class=a>2</div><div \
     class=a>3</div>"
    "design.glass" "3 separate elements"
  && quiet "<style>.a{backdrop-filter:blur(8px)}</style><nav class=a>1</nav><div class=a>2</div>"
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

let%test "proof furniture, stock hosts, sections and the kit" =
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
    "<style>section::before{content:'';display:block;width:300px;height:300px;border-radius:50%;filter:blur(80px);background:#7c3aed}</style><section>a</section><section>b</section>"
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
      (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "design.mono")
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
               use = [];
               avoid = [];
             }))
