(** A Go page's deliverables in the new formats (rewrite/migrate.md 4.2 and 4.5, and each format's
    "changed from Go"): the printable's template translated and its concept's editions and look
    moved into config and CSS; documents, decks, spreadsheets, books and bundles as their new
    readers take them. Read from the page folder; nothing is written. *)

type op =
  | Write of string * string  (** A path relative to the page folder, and its new content. *)
  | Remove of string
      (** A file or folder relative to the page folder that the new format does not read. *)

type result = {
  ops : op list;  (** In order: deliverable by deliverable, each one's writes before removals. *)
  config : (string * Lfm_base.Json.t) list;
      (** Per deliverable key ([printable], [bundle-shops]), an object of the fields to set in
          [deliverables.<key>] of the new lfm.json over what Go's had; a field set to [`Null] is
          removed. *)
  findings : (Lfm_base.Rule.t * Translate.finding) list;
      (** [migrate.template] and [migrate.config] stand in the way of writing; [migrate.deliverable]
          names a decision left to the agent. *)
}

val page : dir:string -> language:string -> result
(** Every deliverable under [dir/deliverables/] that is still in Go's format. [language] is the
    page's, for deliverables whose own config names none. *)
