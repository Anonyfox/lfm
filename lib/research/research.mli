(** The research files (section 12): [human-voices.md] and [competitor-analysis.md], in a page's
    [research/] or a site root's [_research/], read exactly as the lfm-research skill writes them.
    Structure lives only in heading, field and table lines; quotes are blockquotes, so verbatim text
    may hold anything. A parse never stops at a problem: every defect is reported at once. *)

val voices_file : string
val competitors_file : string
val min_voices : int
val min_platforms : int
val min_peers : int
val authors : string list
val methods : string list

val peer_fields : string list
(** The facts recorded for every competitor, in order. *)

(** A page's research ([V001], [P001]) or a site's ([SV001], [SP001]): the two layers append
    independently and never collide. *)
type layer = Page | Site

val voice_prefix : layer -> string
val peer_prefix : layer -> string

(** A research ID: [V012] is a page's voice 12, [SP003] a site's peer 3. *)
module Id : sig
  type t = private { layer : layer; kind : [ `Voice | `Peer ]; n : int  (** Above zero. *) }

  val of_string : string -> t option
  (** The prefix, then three to six digits ([V012], [SV0012]), above zero. *)

  val make : layer -> [ `Voice | `Peer ] -> int -> t
  (** @raise Invalid_argument for a number below 1. *)

  val to_string : t -> string
  (** At least three digits: [V012]. *)
end

type problem = Md.problem = { line : int; message : string; hint : string }

(** How a batch began: from zero, or ongoing for what triggered it. *)
type mode = From_zero | Ongoing of string

type batch = {
  line : int;
  date : Day.t;
  mode : mode;
  queries : string;
  unreachable : string;
  shortfall : string;  (** Why the minimums are not met, when they are not. *)
}

type import = { date : Day.t; origin : string }

type voice = {
  line : int;
  id : Id.t;
  platform : string;
  place : string;
  author : string;
  posted : (Day.t * [ `Year | `Month | `Day ]) option;
      (** The first day of the posted period, and how precise it is; [None]: unknown. *)
  fetched : Day.t option;
  via : string;
  quote : string;
  url : string;
  observer : string;
  imported : import option;
  batch : Day.t option;  (** The date of its batch; [None] before the first batch heading. *)
}

type voices = { title : string; batches : batch list; entries : voice list }

type peer = {
  line : int;
  id : Id.t;
  name : string;
  url : string;
  fetched : Day.t option;
  via : string;
  facts : (string * string) list;
  imported : import option;
  batch : Day.t option;
}

type grid_row = { line : int; column : string; value : string; peers : int }

type competitors = {
  title : string;
  batches : batch list;
  entries : peer list;
  grid : grid_row list;  (** Of the latest batch that has one. *)
  grid_line : int;
  baseline : string;
  gaps : string list;
}

val parse_voices : ?layer:layer -> string -> voices * problem list
(** Entries without a valid ID of the layer are left out; their problem is reported. Problems are
    numbered into {!Md.lines} of the text. *)

val parse_competitors : ?layer:layer -> string -> competitors * problem list
