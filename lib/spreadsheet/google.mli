(** The Google Sheets masters (deliverables.spreadsheet.sheets): buyers get a link that makes them a
    copy of the owner's master, shared as anyone with the link can view. *)

val copy_link : string -> string option
(** A Google Sheets address as the link that makes the buyer a copy ([…/copy]). *)
