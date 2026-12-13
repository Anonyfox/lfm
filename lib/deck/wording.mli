(** What lfm writes around a set of decks, in the buyer's language (rewrite/deck.md 8): the start
    guide, the ZIP's folders and print names, the download page, the listing images and the shop
    facts. English, German, French and Spanish; any other language falls back to English. English
    and German are Go lfm's, word for word. Every sentence passes lfm's copy rules and
    [deliver.meta] (a test). *)

type t = {
  guide_title : string;  (** The start guide's kicker and its file name in the ZIP. *)
  pdf_folder : string;  (** The ZIP's folder of prints. *)
  fonts_folder : string;  (** The ZIP's folder of faces and licences. *)
  decks : string;  (** The guide's list of decks: [Your decks]. *)
  open_ : string;
  powerpoint : string;
  slides : string;  (** Google Slides without a copy link: upload the .pptx. *)
  slides_copy : string;  (** Google Slides with a copy link. *)
  slides_link : string;  (** The copy button: ["Make my Google Slides copy"]. *)
  keynote : string;
  libreoffice : string;
  present_title : string;
  present : string;
  prints : string;
  fill_title : string;
  fill : string;
  fill_done : string;
  restyle : string;
  new_slide : string;
  licence_title : string;
  licence : string;
  version : string;
  included : string;  (** [{} decks] *)
  included_one : string;  (** [1 deck] *)
  slide_count : string;  (** [{} slides] *)
  slide_one : string;
  minutes : string;  (** [{} minutes] *)
  minute_one : string;
  notes : string;  (** [speaker notes], in a deck's facts. *)
  quiz : string;  (** [quiz], in the listing image's caption. *)
  questions : string;  (** [{} quiz questions] *)
  question_one : string;
  answer_key : string;
  notes_file : string;  (** The notes print's name: [<Title> - Notes (A4).pdf]. *)
  quiz_file : string;  (** The quiz sheet's name: [<Title> - Quiz (A4).pdf]. *)
  attendance : string;  (** [attendance sheet], in a deck's facts. *)
  attendance_file : string;
      (** The attendance sheet's name: [<Title> - Attendance (A4).pdf], [Unterweisungsnachweis]. *)
  attendance_guide : string;  (** The start guide's line on the sheet, when a deck has one. *)
  works_with : string;
  languages : string;  (** [Languages: {}] *)
  fonts_included : string;
  zip : string;  (** [one ZIP per language] *)
  heading : string;  (** The download page's title: [Download: {}]. *)
  thanks : string;  (** The download page's first line. *)
  thanks_links : string;  (** Its first line when copy links stand above the files. *)
  link_note : string;  (** Under a copy link on the download page. *)
  keep : string;  (** The download page's last line. *)
  download : string;  (** The download page's name when the product has none. *)
}

val for_lang : string -> t
(** By the language's first subtag; English for any language without its own wording. *)

val languages : string list
(** The languages with their own wording. *)

val fill : string -> string -> string
(** [fill template x]: the template with [{}] replaced by [x]. *)

val count : t -> int -> string
(** [3 decks], [1 deck]. *)

val facts :
  ?attendance:bool -> t -> slides:int -> minutes:int -> notes:bool -> questions:int -> string
(** A deck's facts, Go's [deckFacts]: [11 slides, 15 minutes, speaker notes, 2 quiz questions];
    minutes, notes and questions only when it has them; [attendance sheet] last with
    [~attendance:true]. *)

val prose : t -> string list
(** Every sentence buyers read, for the copy rules. *)
