(** The start guide (rewrite/document.md 8): one or two pages per edition a buyer opens first, in
    the edition's language and on its paper, set in the Look's faces and accent. The documents as
    their files, how to open them in Word, Google Docs (a "Make my Google Docs copy" button per
    document whose master is linked), Pages and LibreOffice, filling in and clearing the highlights,
    restyling through styles, printing at 100 % on the edition's paper, the licence, the seller and
    version. Printed by lfm's own PDF path. Every sentence is lfm's fixed wording (held to the copy
    rules by {!Wording}'s test) or a document's title: nothing the agent writes is judged here. *)

type doc = { key : string;  (** The Markdown file's name, [invoice]. *) title : string }

type input = {
  name : string;  (** The product's name, the guide's h1. *)
  seller : string;  (** [""] for none. *)
  version : string;  (** [""] for none. *)
  docs : (string * string) list;
      (** [deliverables.document.docs]: ["<lang>/<key>"] to a Google Docs address. *)
  theme : Lfm_office.Theme.t;
  fonts : Lfm_office.Fonts.t;
}

type guide = {
  file : string;  (** [<slug>-<edition>-start.pdf]: the print as its own file. *)
  edition : Edition.t;
  html : string;  (** What was printed. *)
  pdf : string;
  pages : int;
}

val slug : string -> string
(** The product's name as a file name, ["documents"] when nothing is left. *)

val file_name : string -> string -> string
(** [file_name title ext]: a title as a file name safe on every system (slashes, colons, asterisks,
    question marks, quotes, angle brackets, bars and control characters dropped, trimmed,
    ["Document"] when empty) with its extension. *)

val zip_name : Edition.t -> string
(** The guide inside the edition's ZIP: [Start here.pdf], [Hier starten.pdf]. *)

val print_name : slug:string -> Edition.t -> string
(** [<slug>-<edition>-start.pdf] *)

val copy_link : string -> string option
(** A Google Docs address ([https://docs.google.com/document/d/<id>…], an id of at least 20 letters,
    digits, [_] and [-]) as the link that makes the buyer a copy ([…/copy]); anything else none. *)

val links : input -> Edition.t -> doc list -> (doc * string) list
(** The edition's documents with a linked master, each with its copy link. *)

val font_faces : ?inline:bool -> Lfm_office.Fonts.t -> string list -> string
(** The [@font-face] rules of every face of the families, each by its file under [fonts/], or with
    [inline] its bytes in the rule (what the print reads). *)

val html : input -> Edition.t -> doc list -> string
(** An edition's guide as the HTML that is printed. *)

val print :
  ?par:Lfm_par.t ->
  dir:string ->
  slug:string ->
  input ->
  (Edition.t * doc list) list ->
  (guide list, string) result
(** Every edition's guide printed on its paper; [dir] is deliverables/document, the folder the fonts
    are read from. *)
