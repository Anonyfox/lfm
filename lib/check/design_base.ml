(* The design family's shared ground (section 13): its rules, the signals one analysis per page
   collects, and the helpers every signal reads the page with. Ported from Go lfm's
   rules_design.go. *)
open Lfm_base
module Color = Lfm_palette.Color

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
let t_script = Tag.v "script"
let t_template = Tag.v "template"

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

(* An element's shape: its tag, sorted classes and child tags, for finding repeated siblings. *)
let shape a i =
  Dom.name a.d i ^ "."
  ^ String.concat "." (List.sort compare (classes a i))
  ^ ">"
  ^ String.concat "," (List.map (Dom.name a.d) (kids a i))
