(** What a buyer or reader receives, the same record for every kind and independent of how it sells
    (rewrite/bundle.md 1): its files with their labels, the copy links, what it is and holds, its
    cover and its listing images. {!Product} places goods by [sell]: an unlisted download page, a
    public one for a freebie, or the page's bundle. *)

type file = { name : string; bytes : string; label : string; note : string }
(** A download: its file name, its bytes, what the button says and the line under it. *)

type cover = { image : string; ratio : float }
(** The product's picture (JPEG or PNG) and its width over its height: a book's cover, the first
    page of its print. *)

type t = {
  name : string;
  version : string;  (** [""] for none. *)
  byline : string;  (** Its authors, or its seller; [""] for none. *)
  about : string list;  (** Paragraphs under its name: a paper's abstract. *)
  summary : string;
      (** One or two sentences on what it is and holds, for search results, shares and a bundle's
          listing. *)
  thanks : string;  (** The paid download page's thanks; [""] for the shared one. *)
  links : Download.link list;  (** Links buyers follow before the files: copy links. *)
  files : file list;
  served : (string * string) list;
      (** Files served beside the page and not listed: what a link points at, such as a paper's HTML
          version. *)
  facts : string list;  (** What the files hold, as the build proved it. *)
  cover : unit -> cover option;
      (** Made only when asked for: a bundle's first listing image shows it. *)
  images : Painted.image list;  (** Its listing images, when it painted them. *)
  schema : string;  (** Its schema.org type: [Book], [ScholarlyArticle], [CreativeWork]. *)
  meta : (string * string) list;
      (** Further [<meta name content>] for its public page; a value that names one of its files
          becomes that file's address. *)
  parts : (string * t) list;
      (** A bundle's units by name: the download lists each unit's links and files under it. *)
  prose : Prose.t list;
      (** What the author wrote that buyers read beside lfm's fixed wording, on its download page
          and in its start guides, with where it was written: {!Product.v} reads it through the copy
          rules ({!Prose.check}). *)
}

val v :
  ?version:string ->
  ?byline:string ->
  ?about:string list ->
  ?summary:string ->
  ?thanks:string ->
  ?links:Download.link list ->
  ?served:(string * string) list ->
  ?facts:string list ->
  ?cover:(unit -> cover option) ->
  ?images:Painted.image list ->
  ?schema:string ->
  ?meta:(string * string) list ->
  ?parts:(string * t) list ->
  ?prose:Prose.t list ->
  name:string ->
  file list ->
  t

val lead : ?lang:string -> max:int -> string -> string
(** As many whole leading sentences of a text as fit in [max] bytes (a summary from an abstract or a
    promise); a first sentence longer than that cut at a word, with an ellipsis. *)

val first_page : string -> cover option
(** A PDF's first page as a cover, painted once and kept ({!Painted.cached}); [None] when it cannot
    be painted. *)

val sold : lang:string -> path:string -> t -> (string * string) list
(** The unlisted download page and the files, inside the output: [<path>/index.html] and
    [<path>/<file>]. Not indexed, no referrer. *)

type back = { label : string; href : string }
(** Where a freebie's page leads: the page that sells. *)

val free :
  lang:string ->
  path:string ->
  url:string option ->
  back:back option ->
  t ->
  (string * string) list * Html.node list
(** The public download page and the files, and the page as a tree: indexed, with [url] as its
    canonical address and Open Graph's, its summary as the description, JSON-LD of its {!schema},
    and a link [back]. *)

val all_files : t -> file list
(** Its files and its parts', in order. *)
