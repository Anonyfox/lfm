(** Every text a buyer reads that lfm builds from the author's words, beside the files and the sales
    page (rewrite/defaults.md 4): a download page's name and description, a shop listing in each
    language, a start guide's own lines (a workbook's guide sheet). One entry point, so a kind hands
    its text over ({!Goods.t}'s [prose], {!Shop_listing}) and never wires the copy rules itself.
    lfm's own fixed wording around it is held clean by each kind's wording test, not judged here:
    judged with the author's lines, it would decide copy.machine's verdict on text the author cannot
    change. *)

type t = {
  text : string;  (** One block: a paragraph, a title, a list item. *)
  at : Lfm_base.Diagnostic.location;  (** Where the author wrote it. *)
  lang : string option;  (** Its language; [None]: told from the text. *)
}

val v : ?lang:string -> at:Lfm_base.Diagnostic.location -> string -> t

val check : ?copy:Lfm_check.Page.copy -> t list -> Lfm_base.Diagnostic.t list
(** The copy rules as on pages ({!Lfm_check.Text_check.check_blocks}: the shared engine and the
    tells with [copyAllow], the project's unscoped bans, placeholders, triplet endings and
    copy.machine), the blocks of each language together, each finding once. *)
