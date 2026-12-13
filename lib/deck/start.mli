(** The start guide (rewrite/deck.md 8, survey 7.5): one or two pages per language a buyer opens
    first, in that language and on its first paper, set in the Look's faces and accent. The decks as
    their files with their facts; how to open them in PowerPoint, Google Slides (a "Make my Google
    Slides copy" button per deck whose master is linked), Keynote and LibreOffice; presenting with
    the notes and the prints; making it theirs through the highlights and the slide master; the
    licence, the seller and version. Printed by lfm's own PDF path. Every sentence is lfm's fixed
    wording (held to the copy rules by {!Wording}'s test) or a deck's title. *)

type deck = {
  key : string;  (** The Markdown file's name, [briefing]. *)
  title : string;
  slides : int;
  minutes : int;  (** 0 when not planned. *)
  notes : bool;  (** Any slide has speaker notes. *)
  questions : int;  (** Slides that ask a question. *)
  attendance : bool;  (** It prints an attendance sheet; the guide says what it is for. *)
}

val deck : Source.t -> deck

type input = {
  name : string;  (** The product's name, the guide's h1. *)
  seller : string;  (** [""] for none. *)
  version : string;  (** [""] for none. *)
  slides : (string * string) list;
      (** [deliverables.deck.slides]: ["<lang>/<key>"] to a Google Slides address. *)
  theme : Lfm_office.Theme.t;
  fonts : Lfm_office.Fonts.t;
}

type guide = {
  file : string;  (** [<slug>-<lang>-start.pdf]: the print as its own file. *)
  lang : string;
  html : string;  (** What was printed. *)
  pdf : string;
  pages : int;
}

val slug : string -> string
(** The product's name as a file name, ["decks"] when nothing is left. *)

val file_name : string -> string -> string
(** [file_name title ext]: a title as a file name safe on every system (slashes, colons, asterisks,
    question marks, quotes, angle brackets, bars and control characters dropped, trimmed, ["Deck"]
    when empty) with its extension. *)

val zip_name : string -> string
(** The guide inside a language's ZIP: [Start here.pdf], [Hier starten.pdf]. *)

val print_name : slug:string -> string -> string
(** [<slug>-<lang>-start.pdf] *)

val copy_link : string -> string option
(** A Google Slides address ([https://docs.google.com/presentation/d/<id>…], an id of at least 20
    letters, digits, [_] and [-]) as the link that makes the buyer a copy ([…/copy]); anything else
    none. *)

val links : input -> string -> deck list -> (deck * string) list
(** A language's decks with a linked master, each with its copy link. *)

val font_faces : ?inline:bool -> Lfm_office.Fonts.t -> string list -> string
(** The [@font-face] rules of every face of the families, each by its file under [fonts/], or with
    [inline] its bytes in the rule (what the print reads). *)

val html : input -> lang:string -> deck list -> string
(** A language's guide as the HTML that is printed. *)

val print :
  ?par:Lfm_par.t ->
  dir:string ->
  slug:string ->
  input ->
  (string * Lfm_office.Paper.t * deck list) list ->
  (guide list, string) result
(** Every language's guide printed on the paper given with it; [dir] is deliverables/deck. *)
