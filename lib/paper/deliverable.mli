(** A paper, checked and built in memory (rewrite/paper.md): lfm.json's [deliverables.paper], the
    concept, the fonts, paper.md, its references against references.lock, the data its charts are
    drawn from and its figures; then, when it parses and the Look's faces are present, its math laid
    out, its charts drawn, its numbers and citations resolved ({!Numbering}), the print HTML laid
    out and printed to a PDF ({!Html.pdf}), and the web version; behind the unlisted path, the
    download page, the PDF, the web version and references.bib. What compile calls for every page
    that has a [deliverables/paper] folder. *)

type input = {
  dir : string;  (** The deliverables/paper folder, as findings name it. *)
  config : Lfm_site.Config.t option;  (** [deliverables.paper] *)
  config_file : string;  (** The lfm.json findings point at when the config is absent. *)
  offers : string list;  (** The names in [offers]. *)
  taken : string -> bool;  (** A first path segment the site already uses. *)
  lang : string;  (** The page's language; [deliverables.paper.language] overrides it. *)
  seller : string option;
      (** [seller.name]: the only organisation the paper may name as its author. *)
}

type t = {
  name : string;  (** The paper's title; [""] without one. *)
  plan : Plan.t option;
  buildable : bool;
  pages : int;  (** Of the PDF; 0 when none was printed. *)
  pdf_name : string;  (** [<slug>.pdf] *)
  pdf : string option;
  web : string option;  (** The HTML version. *)
  previews : (string * string) list;
      (** The web version and the print HTML as lfm dev shows them; never published. *)
  path : string option;  (** The download folder. *)
  output : (string * string) list;  (** Paths inside the output and their bytes. *)
  findings : Lfm_base.Diagnostic.t list;
}

val folder : string
(** [deliverables/paper] *)

val file : string
(** [paper.md] *)

val styles : string list
(** The citation styles [deliverables.paper.style] names: apa, ieee, vancouver, chicago, nature. *)

val make : ?par:Lfm_par.t -> input -> t
(** The paper checked and printed; an unchanged paper answers from memory. *)
