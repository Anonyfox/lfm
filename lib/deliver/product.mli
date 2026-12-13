(** What every deliverable gives compile, the same record for every kind: its files, where they go,
    its findings at the page's levels, and the lines the report says about it. Compile ships, scans
    and reports products without knowing their kind. *)

type t = {
  kind : string;  (** ["printable"], ["book"], … *)
  name : string;  (** The product's name, the kind's plural without one. *)
  page : string;  (** The selling page's path. *)
  path : string option;
      (** The unlisted download folder, when it sells on its page: no page may name it
          ([deliver.leak]). *)
  output : (string * string) list;  (** Paths inside the output and their bytes. *)
  package : string;  (** Its folder inside the distribution ({!Context.distribution}). *)
  distribution : (string * string) list;  (** Paths inside the distribution and their bytes. *)
  previews : (string * string) list;
      (** Paths inside the preview folder: what lfm dev shows; never published. *)
  findings : Lfm_base.Diagnostic.t list;  (** At the page's levels. *)
  editions : (string * int) list;  (** What the report counts: an edition's name and its size. *)
  stores : bool;  (** Sold through shops or stores: it needs no sales page. *)
  owner : string list;  (** What only the owner can still do. *)
  step : string option;  (** The next step, when it is this product's. *)
  calls : string list option;
      (** The site's components its templates call, which count as used as a page's calls do; [None]
          when they could not be read, so that no component is reported unused. *)
}

val v :
  Context.t ->
  kind:string ->
  name:string ->
  ?path:string ->
  ?output:(string * string) list ->
  ?distribution:(string * string) list ->
  ?previews:(string * string) list ->
  ?editions:(string * int) list ->
  ?stores:bool ->
  ?owner:string list ->
  ?step:string ->
  ?calls:string list option ->
  Lfm_base.Diagnostic.t list ->
  t
(** [distribution] and [previews] are named inside the kind's own folder ({!Context.distribution});
    [output] inside the output. [stores] defaults to {!Context.in_shops}; the findings are leveled
    by the page's [rules]. *)

val folder : output:string -> distribution:string -> t -> string option
(** Where its files are on disk once published: the download folder in the output folder [output],
    else its folder in the distribution folder [distribution]. *)

val leaks : t list -> (string * string) list -> Lfm_base.Diagnostic.t list
(** [deliver.leak]: a page (its template, the bytes it ships) that names a product's download
    folder. *)
