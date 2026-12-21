(** Compile a project in memory: every page rendered with its effective config, its site and the
    site's components. Nothing touches the output folder here; {!Publish} writes only a clean
    result. *)

type frame = { path : string; output : string; url : string; html : string; reads : string list }
(** A page as verified, with its output name and the base URL for painting. *)

type preview = {
  frames : frame list;
  files : Lfm_native.Style.file list;
  paths : string list;
  assets : Output.t list;
  downloads : Output.t list;
  packages : Output.t list;
  previews : Output.t list;
}
(** A live build's browser and paint inputs, including pages with errors. No documents. *)

type output = Output.t

type config = Settings.t
(** What a page's config sets for the checks. *)

type deliverable = {
  kind : Lfm_deliver.Kind.t;  (** The builder, independent of the product ID. *)
  name : string;
  page : string;  (** The page that sells it, ["/"]. *)
  editions : (string * int) list;
      (** A printable's editions with their page counts (none when its template could not render); a
          book's chapters written and planned; a spreadsheet's files with its formulas per edition.
      *)
  folder : string option;
      (** Where its files land on publish: the download folder in the output, or its package in the
          distribution; [None] when it made none. *)
  public : string option;
      (** A freebie's address in the site, as its links write it: anyone may download from there. *)
  step : string option;
      (** Its own next step, when it has one: a book's next chapter, a shop listing to write. *)
  stores : bool;  (** It sells in shops or stores, not on its page: a book; [sell: shops]. *)
  owner : string list;
      (** What only the owner can still do for it, such as a spreadsheet's Google Sheets masters. *)
}

type scored = {
  path : string;  (** The page's path, ["/pricing"]. *)
  intensity : Lfm_base.Intensity.t;  (** Its effective intensity (section 14). *)
  scores : Lfm_check.Lighthouse.scores;
}
(** A page verified, as /_dev/ lists it. *)

type result = {
  pages : int;  (** Pages compiled: the ones in scope. *)
  deliverables : deliverable list;  (** Each deliverable built for those pages (6.6). *)
  outputs : output list;
  distribution : output list;
      (** Store packages (6.6): written to {!distribution_dir}, never deployed. *)
  previews : output list;
      (** Deliverables as lfm dev shows them (a spreadsheet's editions as grids): written to
          {!preview_dir}, never deployed. *)
  findings : Lfm_base.Diagnostic.t list;
  partial : bool;  (** Only part of a site was compiled; the rest of its output is kept. *)
  configs : (string * config) list;
      (** Each page's config for the checks, by its output path ([blog/post/index.html]): what
          [lfm check] applies to the same page as deployed. *)
  mounted : string list;
      (** Output paths of the files mounted folders ship ({!Mounts}): someone else's, unchecked. *)
  briefs : Brief.page list;
      (** Each page in scope: the research and concept it stands on, and its phase (section 12). *)
  dated : (string * Updated.entry option) list;
      (** What {!Updated.save} records for each page in scope once the output is published. *)
  verified : int;
      (** Pages parsed, styled and checked by this compile; the others in scope answered from what
          this process verified before (unchanged inputs). *)
  hinted : int;
      (** Images given loading hints from where they render (lazy below the first screen, a high
          fetch priority for the phone's largest first image), in the pages verified now. *)
  sized : int;
      (** Images given the width and height of the file they show, where that changes no layout
          ({!Sizes}). *)
  critical : int;
      (** Pages whose blocking stylesheets were split, their first screen's rules inline
          ({!Critical_css}). *)
  tagged : int;  (** Links given query parameters by [linkParams] ({!Link_params}). *)
  feeds : int;  (** Atom feeds written for pages with [feed] ({!Feed}). *)
  pages_seen : Lfm_check.Site.page list;
      (** Each page in scope with its Lighthouse scores (6.5), in page order. *)
  scored : scored list;  (** The same pages by their path, with their intensity. *)
  images : Media.stats;
      (** The image cache, the entries this build used (swept after a full publish, 6.3), and the
          encode work (6.4). *)
}

val ambient : ?profile:string -> Lfm_base.Day.t -> Digest.t
(** The non-file inputs shared by discovery and the compile for this day and profile. *)

val compile :
  ?schedule:Schedule.t ->
  ?preview:(preview -> unit) ->
  ?profile:string ->
  ?par:Lfm_par.t ->
  ?today:Lfm_base.Day.t ->
  Lfm_site.Discover.project ->
  result
(** [schedule] orders live verification. [preview] receives the files even on errors. [par] spreads
    per-page work over cores; the result is the same with or without it. *)

val frame_dir : string -> string
(** The folder under [.lfm/frames] for a discovered page path. The root page uses [index]. *)

val public_folders : Lfm_site.Discover.project -> (string * string) list
(** The page and site public directories paired with their output prefixes. *)

val named : ?profile:string -> string -> string
(** A folder's name in a profile: [named ~profile:"preview" "_output"] is ["_output-preview"]. *)

val output_dir : ?profile:string -> Lfm_site.Discover.project -> string
(** [output/] of a standalone page, [_output/] of a site's root; a profile's ends in its name:
    [_output-preview/]. *)

val distribution_dir : ?profile:string -> Lfm_site.Discover.project -> string
(** [distribution/] of a standalone page, [_distribution/] of a site's root, a profile's name
    appended. *)

val preview_dir : ?profile:string -> Lfm_site.Discover.project -> string
(** [.lfm/preview/] of the project: what lfm dev serves at /_dev/preview/. *)

val forget : string -> unit
(** Everything kept of a site's results, in this process and in its [.lfm] folder: the next compile
    of the site verifies every page again. *)
