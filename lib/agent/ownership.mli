open Lfm_base

type finding = {
  d : Diagnostic.t;
  key : string;
  pages : string list;
  causes : Windows.change list;
  born : int;
}
(** A finding retains the writes that caused it even when its line moves. *)

type t
(** The site's current findings indexed by identity and by diagnostic. *)

val empty : t
(** The empty index before the first compile. *)

val all : t -> finding list
(** All findings in verdict order. *)

val mem : t -> string -> bool
(** Does this finding identity occur in the current verdict? *)

val assign :
  born:int ->
  string ->
  Diagnostic.t ->
  string list ->
  (Windows.change * Set.Make(String).t) list ->
  finding
(** Attribute a new finding to writes that reach its file or its pages. *)

val update :
  t ->
  previous:Impact.t option ->
  Impact.t ->
  born:int ->
  (Windows.change * Set.Make(String).t) list ->
  Diagnostic.t list ->
  t
(** Retain known causes and attribute new findings using both graphs. [previous] is [None] at
    startup. *)

val label : string -> string
(** Harness name and short session id. *)

val authors : Windows.change list -> string
(** The writers' short names, or [person] for an unclaimed change. *)

val by : t -> Diagnostic.t -> string
(** Who introduced this diagnostic, or [person] when there is no known session. *)

val pages : t -> Diagnostic.t -> string list
(** Named pages, empty for an unlocated site problem or unknown diagnostic. *)
