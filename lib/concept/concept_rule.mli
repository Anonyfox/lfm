(** What every concept check shares (section 12): the rules they report under, the counts a section
    needs, the summary they fill, and the context a section check is given. *)

val format : Lfm_base.Rule.t
val evidence : Lfm_base.Rule.t
val open_ : Lfm_base.Rule.t
val defaults : Lfm_base.Rule.t
val ground : Lfm_base.Rule.t
val deliverables : Lfm_base.Rule.t
val min_voice_notes : int
val min_path_steps : int
val min_rejected : int
val min_facts : int
val min_axes : int
val min_sparks : int
val max_sparks : int
val min_directions : int
val min_spine : int
val min_colors : int
val min_copy : int

(** Where a deliverable's pictures come from, as its plan's [Art:] line says. *)
type art = Drawn | Owner | Licensed | Generated | No_art

type plan = { media : string; moment : string; interaction : string }
(** What a Spine line plans for its section ([""] where it names nothing). *)

type summary = {
  chosen : string;  (** The chosen direction. *)
  voices : int;  (** Distinct voice IDs cited. *)
  peers : int;
  platforms : int;  (** Distinct platforms among the cited voices. *)
  colors : Lfm_palette.Color.t list;  (** The declared palette. *)
  families : string list;  (** As written: a family or a stack. *)
  imagery : int;  (** Planned images, rows waiting on an Open: line left out. *)
  images : (string * Lfm_base.Image_kind.t) list;
      (** Every Imagery row with a kind: its Image cell and its Kind, in order. *)
  open_questions : int;
  use : string list;  (** Exact phrases the Copy section requires. *)
  avoid : string list;  (** And forbids. *)
  art : (string * art) list;  (** Each planned deliverable's art, by kind (lowercase). *)
  spine : plan list;  (** Each Spine line\'s plan, in order. *)
}

type source = file:string -> string -> bool
(** Whether a relative link in [file] names an existing file inside the site (symlinks resolved). *)

type ctx = {
  add : Lfm_base.Rule.t -> string -> int -> string -> string -> unit;
      (** A finding: rule, file, line, message, fix. *)
  sourced : file:string -> line:int -> string -> bool;
      (** A cited line: research IDs or a link; a relative link must name a file inside the site. *)
  intensity : Lfm_base.Intensity.t;
}
(** What every section check shares: where findings go, whether a source a line links exists, and
    the page's intensity. *)

val need : ctx -> Concept.section -> bool -> string -> string -> unit
(** [need cx s ok message fix]: a [concept.format] finding at the section unless [ok]. *)

val rich : ctx -> bool
(** The page is balanced or immersive. *)
