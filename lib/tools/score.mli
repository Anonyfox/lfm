(** [lfm tools score] (rewrite/tools.md): Lighthouse's four category scores without Chrome, for a
    page, a folder or a sitemap. [--min] makes it a gate; [--lhr] gives Lighthouse's own report JSON
    per page. *)

type category = Performance | Accessibility | Best_practices | Seo

val parse_min : string -> ((category * int) list, string) result
(** ["90"] for all four categories, or ["performance=95,seo=100"] (also [perf], [a11y], [bp],
    [best-practices]). [Error] says what is wrong, for a usage finding. *)

val run :
  par:Lfm_par.t ->
  version:string ->
  ?origin:string ->
  ?base:string ->
  ?min:(category * int) list ->
  ?lhr_out:bool ->
  ?out:string ->
  string ->
  Tool.t
(** One run: the scores of every page the input names, the failing audits as findings, a
    [tools.score] error for each score below [min]. With [lhr_out], one report goes to stdout (or
    the [out] file), several into the [out] folder as Lighthouse CI names them
    ([lhr-<ms>-<n>.json]). *)

val lhr :
  version:string -> fetch_time:float -> url:string -> Lfm_check.Lighthouse.scores -> Lfm_base.Json.t
(** Lighthouse's report JSON (LHR) for one page. *)
