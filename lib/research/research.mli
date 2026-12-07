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

type problem = { line : int; message : string; hint : string }

type batch = {
  line : int;
  date : Day.t;
  trigger : string;  (** What triggered an ongoing batch; [""] from zero. *)
  queries : string;
  unreachable : string;
  shortfall : string;  (** Why the minimums are not met, when they are not. *)
}

type import = { date : Day.t; origin : string }
type precision = Unknown | Year | Month | Day

type voice = {
  line : int;
  id : int;
  platform : string;
  place : string;
  author : string;
  posted : Day.t option;  (** The first day of the posted period. *)
  precision : precision;
  fetched : Day.t option;
  via : string;
  quote : string;
  url : string;
  observer : string;
  imported : import option;
  batch : int;  (** Index into the file's batches; [-1] before the first heading. *)
}

type voices = { title : string; batches : batch list; entries : voice list }

type peer = {
  line : int;
  id : int;
  name : string;
  url : string;
  fetched : Day.t option;
  via : string;
  facts : (string * string) list;
  imported : import option;
  batch : int;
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

val lines : string -> string array
(** The file's lines without endings, CRLF read as LF; problems are numbered from 1 into this. *)

val parse_voices : ?layer:layer -> string -> voices * problem list
val parse_competitors : ?layer:layer -> string -> competitors * problem list
val parse_import : string -> int -> (import, problem) result

val blockquote : string -> string
(** Verbatim text as quote lines that parse back to exactly the same text. *)
