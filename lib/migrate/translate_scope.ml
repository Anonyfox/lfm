open Jinja_tree
module G = Gotmpl
module J = Lfm_base.Json

type finding = { file : string; line : int; message : string; fix : string }

type component = {
  name : string;
  html : string;
  css : string list;
  js : string list;
  from : string;
}

type output = {
  html : string;
  css : string list;
  js : string list;
  components : component list;
  findings : finding list;
  sorted : string list list;
  lacking : string list;
}

type page = {
  file : string;
  source : string;
  partial : string -> (string * string) option;
  templates : (string * string) list;
  data : J.t;
  urls : (string * string) list;
  browser_data : string list;
  renames : (string * string) list;
  offer_details : (string * string) list;
  printable : bool;
  variants : (string * string list) list;
}

(* ── Names ── *)

let reserved =
  [ "page"; "site"; "loop"; "caller"; "true"; "false"; "none"; "and"; "or"; "not"; "in"; "is";
    "if"; "else"; "elif"; "for"; "endfor"; "endif"; "set"; "call"; "raw"; "range"; "edition";
    "printable"; "data" ]
  @ Lfm_tmpl.Ast.filter_names
[@@ocamlformat "disable"]

let component_name name =
  let base = Filename.basename name in
  let base =
    List.fold_left
      (fun s suf ->
        if String.ends_with ~suffix:suf s then String.sub s 0 (String.length s - String.length suf)
        else s)
      base
      [ ".html.tmpl"; ".tmpl"; ".html" ]
  in
  let dir =
    let d = Filename.dirname name in
    let d =
      if String.starts_with ~prefix:"partials" d then String.sub d 8 (String.length d - 8) else d
    in
    String.concat "_" (List.filter (( <> ) "") (String.split_on_char '/' d))
  in
  let raw = if dir = "" || dir = "." then base else dir ^ "_" ^ base in
  let b = Buffer.create (String.length raw) in
  String.iteri
    (fun i c ->
      match c with
      | 'A' .. 'Z' ->
          (* A word starts at a capital after a small letter or digit, or at the last capital of a
             run that a small letter follows: ISODate is iso_date, ID is id. *)
          let lower = function 'a' .. 'z' | '0' .. '9' -> true | _ -> false in
          let starts =
            i > 0
            && (lower raw.[i - 1]
               || i + 1 < String.length raw
                  && (match raw.[i - 1] with 'A' .. 'Z' -> true | _ -> false)
                  && match raw.[i + 1] with 'a' .. 'z' -> true | _ -> false)
          in
          if starts && Buffer.length b > 0 && Buffer.nth b (Buffer.length b - 1) <> '_' then
            Buffer.add_char b '_';
          Buffer.add_char b (Char.lowercase_ascii c)
      | 'a' .. 'z' | '0' .. '9' -> Buffer.add_char b c
      | _ ->
          if Buffer.length b > 0 && Buffer.nth b (Buffer.length b - 1) <> '_' then
            Buffer.add_char b '_')
    raw;
  let s = Buffer.contents b in
  let s = if String.ends_with ~suffix:"_" s then String.sub s 0 (String.length s - 1) else s in
  let s =
    match s with "" -> "part" | s when s.[0] >= '0' && s.[0] <= '9' -> "part_" ^ s | s -> s
  in
  if List.mem s reserved then s ^ "_part" else s

(* Go struct fields (a printable generator's results, the edition's size) are capitalized; lfm's
   are snake_case. Keys of the printable's data are JSON's and stay as written. *)
let field_name = function
  | "IsoDate" -> "date" (* Go's method on a day; lfm's day has the date as text *)
  | f -> if f <> "" && f.[0] >= 'A' && f.[0] <= 'Z' then component_name f else f

(* ── State ── *)

type dotv =
  | Page  (** The page's config. *)
  | Print  (** A printable's view: edition, printable, data. *)
  | Inputs of { fold : bool; pages : string list }
      (** A component's own root: its fields are its inputs; [pages] are inputs that hold the page.
      *)
  | Page_as of ex  (** The page, held by a name (a component's input). *)
  | Ex of ex
  | Dict of (string * dotv) list

type comp_state = {
  mutable inputs : string list;  (** In first-use order. *)
  mutable css_c : string list;
  mutable js_c : string list;
}

type st = {
  pg : page;
  mutable findings : finding list;
  mutable comps : component list;  (** Newest first. *)
  mutable sorted : string list list;
  mutable lacking : string list;  (** Components called without a value this page lacks. *)
  elems : (string, J.t option list) Hashtbl.t;
      (** Each loop variable's possible values, from the data it walks; [None] a missing one. *)
  declared : (string, unit) Hashtbl.t;  (** Names a {% set %} made, which later sets may change. *)
  memo : (string, string * string list * bool) Hashtbl.t;
      (** By name and call kind: the call name, its inputs, whether it takes its dot whole. *)
  used_names : (string, unit) Hashtbl.t;  (** Call names given, per page. *)
  defines : (string, string * G.node list) Hashtbl.t;
  mutable stack : string list;
  inline : string -> bool;
  generated : (string, unit) Hashtbl.t;
      (** Local names holding a generator's result or a part of one: their fields are Go's. *)
}

type env = {
  dot : dotv;
  root : dotv;
  vars : (string * ex) list;
  file : string;
  cs : comp_state option;  (** Inside a component. *)
  component : bool;  (** In a component's own template (not the page's, not written in place). *)
  names : (string, unit) Hashtbl.t;  (** Local names taken in this template. *)
  in_loop : bool;
  defined : ex list;  (** Values a condition around here asked for: [x is defined and …]. *)
}

exception Refused of int * string * string

let refuse line message fix = raise (Refused (line, message, fix))

let fresh env base =
  let base = component_name base in
  let rec go k =
    let n = if k = 1 then base else base ^ string_of_int k in
    if Hashtbl.mem env.names n then go (k + 1)
    else (
      Hashtbl.replace env.names n ();
      n)
  in
  go 1
