(** Critical CSS (6.5, tier 2): of a page's render-blocking stylesheet, the rules its first screen
    needs at every viewport, verified by laying the page out again with only those rules (see
    native/rust/src/critical.rs). *)

type input = {
  html : string;  (** The page as it ships. *)
  base : string;  (** Its absolute URL. *)
  sheets : string list;
      (** The absolute URLs of the stylesheets the page blocks on, in order; each one of the files.
      *)
}

type answer =
  | Split of string
      (** The critical rules of all the stylesheets, in their order; the first screen is the same
          with them alone. *)
  | Kept of string
      (** Why the stylesheet keeps blocking: what differed, or that nothing is gained. *)

val split :
  ?par:Lfm_par.t ->
  files:Style.file list ->
  ('k * input) list ->
  (('k * (answer, string) Stdlib.result) list, string) Stdlib.result
(** Every page in one call, in parallel; [files] as {!Style.compute} takes them. *)
