(** deliverables/spreadsheet/workbook.json (rewrite/spreadsheet.md 3.1): the sheets of the product,
    its editions, the datasets it is checked with and what they must compute. Go lfm's schema, read
    with positions: every problem points at its JSON path and line. *)

type text =
  | One of string
  | By_lang of (string * string) list
      (** A string, or one per language: [{"en": "Log", "de": "Buchungen"}]. *)

type text_list = List_one of string list | List_by_lang of (string * string list) list

(** A value datasets, seeds, defaults and expectations hold. *)
type raw =
  | Null
  | Num of float
  | Bool of bool
  | Str of string
  | Localized of (string * string) list  (** An object of texts, one per language. *)
  | Other of string  (** Anything else (a list, a nested object), described. *)

type edition = { key : string; language : string; currency : string }

type highlight = { cond : string; style : string }
(** [if]: ["<0"] or a formula. *)

type chart = {
  ctype : string;  (** pie, doughnut, column, bar, line *)
  title : text;
  labels : string;
  values : string;
  at : string;
  cwidth : int;  (** Pixels; 0 for the default. *)
  cheight : int;
}

type column = {
  ckey : string;
  ctitle : text;
  ctype : string;  (** text, number, money, percent, date, enum *)
  cvalues : text_list;
  cfrom : string;
  cformula : string;
  cwidth : float;
  chighlight : highlight list;
  cnote : text;
}

type cell = {
  pos : string;  (** [at]: a report's A1 position *)
  name : string;
  label : text;
  text : text;
  value : raw;  (** An input's default; [Null] when absent. *)
  formula : string;
  typ : string;
  style : string;
  values : text_list;
  from : string;
  highlight : highlight list;
  note : text;
  merge : int;
}

type row = (string * raw) list
(** Column key to value, in source order. *)

type sheet = {
  key : string;
  name : text;
  kind : string;  (** guide, form, table, report *)
  hidden : bool;
  lines : text list;
  cells : cell list;
  columns : column list;
  rows : int;
  seed : row list;
  charts : chart list;
  widths : float list;
}

type dataset = { tables : (string * row list) list; dcells : (string * raw) list }

type t = {
  editions : edition list;
  today : string;
  words : (string * text) list;
  sheets : sheet list;
  cover : string;
      (** The sheet key the first listing image shows; [""]: lfm picks the strongest view. *)
  datasets : (string * dataset) list;  (** In source order. *)
  expect : (string * (string * raw) list) list;  (** dataset -> cell -> value *)
}

val empty : string
(** ["empty"]: the blank template's dataset. *)

val example : string
(** ["example"]: the filled example's dataset. *)

val text_in : text -> string -> string
(** The text for a language: its own, the language without its region, English, else the first by
    language key. *)

val text_empty : text -> bool
val text_missing : text -> string list -> string list
val list_in : text_list -> string -> string list
val list_empty : text_list -> bool

val texts : t -> string -> (string * string) list
(** Every text a buyer reads in an edition of this language, with its JSON path: sheet names, guide
    lines, labels, notes, titles, choices, words and the text in seed and dataset rows. *)

val localized : raw -> string -> raw
(** A localized value picked for a language, as a [Str]; anything else as it is. *)

val raw_to_string : raw -> string
(** As a finding names a value. *)

type problem = { path : string; message : string; fix : string }
(** A defect at a JSON path such as [sheets[2].columns[0].type]. *)

val read : string -> (t * Lfm_base.Json_src.t, problem list * Lfm_base.Json_src.t option) result
(** The workbook, or every problem found reading it: JSON that does not parse, unknown fields,
    values of the wrong kind. The parsed tree comes back either way when the JSON parsed, so
    problems can be located. *)

val locate : file:string -> Lfm_base.Json_src.t option -> string -> Lfm_base.Diagnostic.location
(** The position of a JSON path in the workbook: the deepest value the path reaches; keys may hold
    dots ([expect.example.log.amount[3]]). Line 1 when nothing matches. *)

val validate : t -> problem list
(** Go's structural checks before anything is laid out, with its messages: keys, editions and
    currencies, sheet names Excel refuses, texts missing an edition's language, kinds, types,
    styles, enums without choices, highlight styles, dataset names, expectations of no dataset. *)

val key_ok : string -> bool
(** Lowercase letters, digits and underscores, starting with a letter. *)

val max_sheet_name : int
(** 31: the longest sheet name Excel takes, in characters. *)

val max_rows : int
(** 50,000: the most rows a table may prepare. *)

val types : string list
val styles : string list

val workbook_fields : string list
(** The fields workbook.json reads at its top level. *)

val sheet_fields : string list
(** The fields of a sheet. *)

val cell_fields : string list
(** The fields of a form's or report's cell. *)

val column_fields : string list
(** The fields of a table's column: no [style], which follows from the formula. *)

val marks : string list
val chart_types : string list
