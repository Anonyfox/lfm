(** [lfm check] (section 7): any built page or site, however it was made. A folder, an [.html] file
    or a URL is read within the limits, checked with the whole catalogue as browsers read it, and,
    when it is the output of an lfm site or page (found beside it, or named with [--source]),
    checked with that source's config and compared with what the source compiles to now. *)

type summary = {
  target : string;
  pages : int;  (** Pages checked. *)
  source : string option;  (** The source the target was paired with. *)
  findings : Lfm_base.Diagnostic.t list;
  skipped : (string * string) list;  (** Rules that did not run, and why. *)
  lighthouse : (string * Lfm_check.Lighthouse.scores) list;  (** Each page's Lighthouse scores. *)
}

val text_target : string -> bool
(** A [.txt] or [.md] file name. *)

val run : ?par:Lfm_par.t -> ?origin:string -> ?source:string -> ?lang:string -> string -> summary
(** A [.txt] or [.md] file is read as prose and checked with the copy rules
    ({!Lfm_check.Text_check}), in the language [lang] when given. *)
