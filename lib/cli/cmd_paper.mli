(** [lfm paper cite]: a work's BibTeX entry and registry record, fetched once (rewrite/paper.md 8).
*)

val run : json:bool -> Args.parsed -> int

val report :
  ?supply:Lfm_paper.Cite.supply ->
  fetch:Lfm_paper.Cite.fetch ->
  today:string ->
  page:string ->
  string ->
  Lfm_base.Report.t
(** The report for citing one identifier into [page]'s deliverables/paper. *)
