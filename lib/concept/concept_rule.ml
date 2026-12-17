(* What every concept check shares (section 12): the rules they report under, the counts a section
   needs, the summary they fill, and the context a section check is given. *)
open Lfm_base
module C = Concept
module Color = Lfm_palette.Color

let min_voice_notes = 8
let min_path_steps = 3
let min_rejected = 2
let min_facts = 10
let min_axes = 5
let min_sparks = 3
let max_sparks = 5
let min_directions = 8
let min_spine = 3
let min_colors = 3
let min_copy = 3

let deliverables =
  Rule.define "concept.deliverables" ~severity:Severity.Error ~fixed:true
    ~help:
      "Errors when the page sells a deliverable (a folder in deliverables/) that concept.md does \
       not plan: its Deliverables section needs a ### block per deliverable with a Spark (the \
       product's organizing idea, from a detail of the buyer's world, citing a voice), a Device \
       (the visual mark from the Spark that recurs on every page), a Better line (what buyers miss \
       in the products they have, citing research) and at least two obvious versions struck with a \
       reason. A product planned from no research is the typical product; its look comes from the \
       concept's Palette and Type."
    "Every product the page sells is planned in concept.md from the research."

let format =
  Rule.define "concept.format" ~severity:Severity.Warning ~fixed:true
    ~help:
      "Warns when concept.md misses a section of the lfm-design format or a section does not hold \
       its decision in the expected shape: cited list items, the axes, palette, type and imagery \
       tables, numbered directions marked chosen or struck, the motion fields, and for balanced \
       and immersive pages the media, moment and interaction each Spine section brings. \
       Implementation reads this file as its only brief, so a missing or malformed section is a \
       decision nobody made. Fix the named line to match the format lfm skills design prints; \
       facts and Source cells cite research IDs, web sources or relative Markdown links to files \
       inside the site."
    "concept.md has every section of the lfm-design format, each holding a decision."

let evidence =
  Rule.define "concept.evidence" ~severity:Severity.Warning ~fixed:true
    ~help:
      "Warns when concept.md cites research IDs that do not exist, cites too little of the \
       research the page stands on (a third of the voices up to 20, three platforms, five peers), \
       or a site's concept cites one page's research. A concept that cites a handful of quotes \
       from one source is the builder's taste with footnotes. Cite the voices and peers that \
       support each decision, and collect more research first when the files are thin."
    "concept.md cites existing research, broadly enough to stand on it."

let open_ =
  Rule.define "concept.open" ~severity:Severity.Warning ~fixed:true
    ~help:
      "Warns for every \"Open: <question>\" in concept.md, a product's plan (a book's concept.md) \
       or a listing.md: facts only the owner can supply, such as the price or the deliverable, and \
       content that must be sourced before building. Implementation must not invent these. Answer \
       each with the owner or the sources, replace the line with the decision, and compile again."
    "The concept, plans and listings have no questions left open for the owner."

let defaults =
  Rule.define "concept.defaults" ~severity:Severity.Warning ~fixed:true
    ~help:
      "Warns when the declared palette uses the stock indigo or violet accents or holds no pair \
       readable as text, when a typeface comes from the generator display roster or one stock sans \
       does everything, and when the page plans no imagery. These defaults make a page read as \
       generated before anyone reads a word. Choose from the research instead; when the subject \
       truly calls for one, say why in the Source column and set this rule to off in rules."
    "concept.md avoids the palette, type and imagery defaults of generated pages."

let ground =
  Rule.define "concept.ground" ~severity:Severity.Error ~fixed:true
    ~help:
      "Errors when a declared palette colour is a warm off-white (OKLCH L at least 0.88, chroma \
       0.004 to 0.045, hue 45 to 115 degrees). Cream and beige grounds read as generated. Use \
       white, cool or neutral grey, dark, or a saturated colour from the subject."
    "The concept's palette has no warm off-white."

(* ── The summary the compile report and the page checks use ── *)

(** Where a deliverable's pictures come from, as its plan's [Art:] line says. *)
type art = Drawn | Owner | Licensed | Generated | No_art

type plan = { media : string; moment : string; interaction : string }

type summary = {
  chosen : string;  (** The chosen direction. *)
  voices : int;  (** Distinct voice IDs cited. *)
  peers : int;
  platforms : int;  (** Distinct platforms among the cited voices. *)
  colors : Color.t list;  (** The declared palette. *)
  families : string list;  (** As written: a family or a stack. *)
  imagery : int;  (** Planned images, rows waiting on an Open: line left out. *)
  images : (string * Lfm_base.Image_kind.t) list;
      (** Every Imagery row with a kind: its Image cell and its Kind, in order. *)
  open_questions : int;
  use : string list;  (** Exact phrases the Copy section requires. *)
  avoid : string list;  (** And forbids. *)
  art : (string * art) list;
  spine : plan list;
}

type source = file:string -> string -> bool
(** Whether a relative link in [file] names an existing file inside the site (symlinks resolved). *)

(* What every section check shares: where findings go, whether a source a line links exists, and the
   page's intensity. *)
type ctx = {
  add : Rule.t -> string -> int -> string -> string -> unit;
  sourced : file:string -> line:int -> string -> bool;
      (** A cited line: research IDs or a link; a relative link must name a file inside the site. *)
  intensity : Intensity.t;
}

let need cx (s : C.section) ok message hint =
  if not ok then cx.add format s.file s.line message hint

let rich cx = Intensity.compare cx.intensity Balanced >= 0
