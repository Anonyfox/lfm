open Lfm_base
module J = Json_src

type text = One of string | By_lang of (string * string) list
type text_list = List_one of string list | List_by_lang of (string * string list) list

type raw =
  | Null
  | Num of float
  | Bool of bool
  | Str of string
  | Localized of (string * string) list
  | Other of string

type edition = { key : string; language : string; currency : string }
type highlight = { cond : string; style : string }

type chart = {
  ctype : string;
  title : text;
  labels : string;
  values : string;
  at : string;
  cwidth : int;
  cheight : int;
}

type column = {
  ckey : string;
  ctitle : text;
  ctype : string;
  cvalues : text_list;
  cfrom : string;
  cformula : string;
  cwidth : float;
  chighlight : highlight list;
  cnote : text;
}

type cell = {
  pos : string;
  name : string;
  label : text;
  text : text;
  value : raw;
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

type sheet = {
  key : string;
  name : text;
  kind : string;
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
  datasets : (string * dataset) list;
  expect : (string * (string * raw) list) list;
}

let empty = "empty"
let example = "example"
let max_sheet_name = 31
let max_rows = 50000
let types = [ "text"; "number"; "money"; "percent"; "date"; "enum" ]
let styles = [ "title"; "heading"; "label"; "input"; "output"; "note"; "total" ]
let marks = [ "good"; "bad"; "warn"; "muted" ]
let chart_types = [ "pie"; "doughnut"; "column"; "bar"; "line" ]
let base lang = match String.index_opt lang '-' with Some i -> String.sub lang 0 i | None -> lang

let text_in t lang =
  match t with
  | One s -> s
  | By_lang l -> (
      match List.assoc_opt lang l with
      | Some s -> s
      | None -> (
          match List.assoc_opt (base lang) l with
          | Some s -> s
          | None -> (
              match List.assoc_opt "en" l with
              | Some s -> s
              | None -> ( match List.sort compare l with (_, s) :: _ -> s | [] -> ""))))

let text_empty = function One s -> s = "" | By_lang l -> l = []

let text_missing t langs =
  match t with
  | One _ -> []
  | By_lang l -> List.filter (fun lang -> not (List.mem_assoc lang l)) langs

let list_in t lang =
  match t with
  | List_one l -> l
  | List_by_lang l -> (
      match List.assoc_opt lang l with
      | Some x -> x
      | None -> (
          match List.assoc_opt (base lang) l with
          | Some x -> x
          | None -> Option.value ~default:[] (List.assoc_opt "en" l)))

(* Every text a buyer reads in a language's edition, with its JSON path: sheet names, guide lines,
   labels, notes, titles, choices, words, and the text the example and seed rows fill in. *)
let texts w lang =
  let out = ref [] in
  let put path s = if String.trim s <> "" then out := (path, s) :: !out in
  let text path t = put path (text_in t lang) in
  let list path l =
    List.iteri (fun k s -> put (Printf.sprintf "%s[%d]" path k) s) (list_in l lang)
  in
  let raw path = function Str s -> put path s | Localized l -> text path (By_lang l) | _ -> () in
  let rows path rs =
    List.iteri
      (fun r row -> List.iter (fun (k, v) -> raw (Printf.sprintf "%s[%d].%s" path r k) v) row)
      rs
  in
  List.iter (fun (k, t) -> text ("words." ^ k) t) w.words;
  List.iteri
    (fun i (sh : sheet) ->
      let p = Printf.sprintf "sheets[%d]" i in
      text (p ^ ".name") sh.name;
      List.iteri (fun k t -> text (Printf.sprintf "%s.lines[%d]" p k) t) sh.lines;
      List.iteri
        (fun j (c : cell) ->
          let cp = Printf.sprintf "%s.cells[%d]" p j in
          text (cp ^ ".label") c.label;
          text (cp ^ ".text") c.text;
          text (cp ^ ".note") c.note;
          list (cp ^ ".values") c.values;
          raw (cp ^ ".value") c.value)
        sh.cells;
      List.iteri
        (fun j (c : column) ->
          let cp = Printf.sprintf "%s.columns[%d]" p j in
          text (cp ^ ".title") c.ctitle;
          text (cp ^ ".note") c.cnote;
          list (cp ^ ".values") c.cvalues)
        sh.columns;
      List.iteri
        (fun j (c : chart) -> text (Printf.sprintf "%s.charts[%d].title" p j) c.title)
        sh.charts;
      rows (p ^ ".seed") sh.seed)
    w.sheets;
  List.iter
    (fun (n, d) ->
      List.iter (fun (t, rs) -> rows (Printf.sprintf "datasets.%s.tables.%s" n t) rs) d.tables;
      List.iter (fun (c, v) -> raw (Printf.sprintf "datasets.%s.cells.%s" n c) v) d.dcells)
    w.datasets;
  List.rev !out

let list_empty = function List_one l -> l = [] | List_by_lang l -> l = []
let localized v lang = match v with Localized l -> Str (text_in (By_lang l) lang) | v -> v

let raw_to_string = function
  | Null -> "null"
  | Num f -> Value.general f
  | Bool b -> if b then "true" else "false"
  | Str s -> Text.quote s
  | Localized _ -> "a text per language"
  | Other what -> what

type problem = { path : string; message : string; fix : string }

(* ── Reading: one decoder per type, every problem collected with its path ── *)

type reader = { mutable problems : problem list }

let wrong r path what =
  r.problems <-
    {
      path;
      message = Printf.sprintf "%s is not %s." (if path = "" then "The workbook" else path) what;
      fix = "Fix the value; 'lfm skills spreadsheet' shows the format.";
    }
    :: r.problems

(* [hints]: a fix of its own for a field that belongs elsewhere, by its name. *)
let fields ?(hints = []) r path (j : J.t) known =
  match j.value with
  | Object members ->
      List.iter
        (fun ((k : J.key), _) ->
          if not (List.mem k.name known) then
            r.problems <-
              {
                path = (if path = "" then k.name else path ^ "." ^ k.name);
                message =
                  Printf.sprintf "Unknown field %s%s." (Text.quote k.name)
                    (if path = "" then "" else " in " ^ path);
                fix =
                  (match List.assoc_opt k.name hints with
                  | Some h -> h
                  | None -> "Use the fields lfm reads: " ^ String.concat ", " known ^ ".");
              }
              :: r.problems)
        members;
      List.map (fun ((k : J.key), v) -> (k.name, v)) members
  | Null -> []
  | _ ->
      wrong r path "an object";
      []

let join path k = if path = "" then k else path ^ "." ^ k
let get members k = List.assoc_opt k members

let str r path = function
  | None -> ""
  | Some (j : J.t) -> (
      match j.value with
      | String s -> s
      | Null -> ""
      | _ ->
          wrong r path "text";
          "")

let boolean r path = function
  | None -> false
  | Some (j : J.t) -> (
      match j.value with
      | Bool b -> b
      | Null -> false
      | _ ->
          wrong r path "true or false";
          false)

let number r path = function
  | None -> 0.
  | Some (j : J.t) -> (
      match j.value with
      | Int i -> float i
      | Float f -> f
      | Null -> 0.
      | _ ->
          wrong r path "a number";
          0.)

let int r path = function
  | None -> 0
  | Some (j : J.t) -> (
      match j.value with
      | Int i -> i
      | Null -> 0
      | _ ->
          wrong r path "a whole number";
          0)

let list r path f = function
  | None -> []
  | Some (j : J.t) -> (
      match j.value with
      | Array l -> List.mapi (fun i x -> f (Printf.sprintf "%s[%d]" path i) x) l
      | Null -> []
      | _ ->
          wrong r path "a list";
          [])

let map r path f = function
  | None -> []
  | Some (j : J.t) -> (
      match j.value with
      | Object m -> List.map (fun ((k : J.key), v) -> (k.name, f (join path k.name) v)) m
      | Null -> []
      | _ ->
          wrong r path "an object";
          [])

let text r path = function
  | None -> One ""
  | Some (j : J.t) -> (
      match j.value with
      | String s -> One s
      | Null -> One ""
      | Object _ ->
          By_lang
            (map r path
               (fun p (v : J.t) ->
                 match v.value with
                 | String s -> s
                 | _ ->
                     wrong r p "text";
                     "")
               (Some j))
      | _ ->
          wrong r path "text, or an object of texts per language";
          One "")

let text_list r path = function
  | None -> List_one []
  | Some (j : J.t) -> (
      let strings p v = list r p (fun p v -> str r p (Some v)) (Some v) in
      match j.value with
      | Array _ -> List_one (strings path j)
      | Null -> List_one []
      | Object _ -> List_by_lang (map r path strings (Some j))
      | _ ->
          wrong r path "a list, or an object of lists per language";
          List_one [])

let rec raw (j : J.t) =
  match j.value with
  | Null -> Null
  | Bool b -> Bool b
  | Int i -> Num (float i)
  | Float f -> Num f
  | String s -> Str s
  | Object m ->
      let texts =
        List.filter_map
          (fun ((k : J.key), (v : J.t)) ->
            match raw v with
            | Str s -> Some (k.name, s)
            | Num f -> Some (k.name, Value.general f)
            | Bool b -> Some (k.name, if b then "true" else "false")
            | _ -> None)
          m
      in
      if List.length texts = List.length m then Localized texts else Other "an object"
  | Array _ -> Other "a list"

let highlight r path j : highlight =
  let m = fields r path j [ "if"; "style" ] in
  { cond = str r (join path "if") (get m "if"); style = str r (join path "style") (get m "style") }

let chart r path j =
  let m = fields r path j [ "type"; "title"; "labels"; "values"; "at"; "width"; "height" ] in
  let s k = str r (join path k) (get m k) in
  {
    ctype = s "type";
    title = text r (join path "title") (get m "title");
    labels = s "labels";
    values = s "values";
    at = s "at";
    cwidth = int r (join path "width") (get m "width");
    cheight = int r (join path "height") (get m "height");
  }

let column_fields =
  [ "key"; "title"; "type"; "values"; "from"; "formula"; "width"; "highlight"; "note" ]

let cell_fields =
  [
    "at";
    "name";
    "label";
    "text";
    "value";
    "formula";
    "type";
    "style";
    "values";
    "from";
    "highlight";
    "note";
    "merge";
  ]

let sheet_fields =
  [
    "key"; "name"; "kind"; "hidden"; "lines"; "cells"; "columns"; "rows"; "seed"; "charts"; "widths";
  ]

let workbook_fields = [ "editions"; "today"; "words"; "sheets"; "cover"; "datasets"; "expect" ]

(* A column's style follows from its formula, so a skill or a habit from cells that sets one is
   told so rather than handed the field list. *)
let column_hints =
  [
    ( "style",
      "Leave it out: a column without a formula is an input and takes the input style, a column \
       with one is an output; highlight colours a column's cells by their value." );
  ]

let column r path j =
  let m = fields ~hints:column_hints r path j column_fields in
  let s k = str r (join path k) (get m k) in
  {
    ckey = s "key";
    ctitle = text r (join path "title") (get m "title");
    ctype = s "type";
    cvalues = text_list r (join path "values") (get m "values");
    cfrom = s "from";
    cformula = s "formula";
    cwidth = number r (join path "width") (get m "width");
    chighlight = list r (join path "highlight") (highlight r) (get m "highlight");
    cnote = text r (join path "note") (get m "note");
  }

let cell r path j =
  let m = fields r path j cell_fields in
  let s k = str r (join path k) (get m k) in
  {
    pos = s "at";
    name = s "name";
    label = text r (join path "label") (get m "label");
    text = text r (join path "text") (get m "text");
    value = (match get m "value" with Some v -> raw v | None -> Null);
    formula = s "formula";
    typ = s "type";
    style = s "style";
    values = text_list r (join path "values") (get m "values");
    from = s "from";
    highlight = list r (join path "highlight") (highlight r) (get m "highlight");
    note = text r (join path "note") (get m "note");
    merge = int r (join path "merge") (get m "merge");
  }

let row r path (j : J.t) =
  match j.value with
  | Object m -> List.map (fun ((k : J.key), v) -> (k.name, raw v)) m
  | _ ->
      wrong r path "an object of column keys and values";
      []

let sheet r path j =
  let m = fields r path j sheet_fields in
  let at k = join path k in
  {
    key = str r (at "key") (get m "key");
    name = text r (at "name") (get m "name");
    kind = str r (at "kind") (get m "kind");
    hidden = boolean r (at "hidden") (get m "hidden");
    lines = list r (at "lines") (fun p v -> text r p (Some v)) (get m "lines");
    cells = list r (at "cells") (cell r) (get m "cells");
    columns = list r (at "columns") (column r) (get m "columns");
    rows = int r (at "rows") (get m "rows");
    seed = list r (at "seed") (row r) (get m "seed");
    charts = list r (at "charts") (chart r) (get m "charts");
    widths = list r (at "widths") (fun p v -> number r p (Some v)) (get m "widths");
  }

let dataset r path j =
  let m = fields r path j [ "tables"; "cells" ] in
  {
    tables = map r (join path "tables") (fun p v -> list r p (row r) (Some v)) (get m "tables");
    dcells = map r (join path "cells") (fun _ v -> raw v) (get m "cells");
  }

let edition r path j =
  let m = fields r path j [ "key"; "language"; "currency" ] in
  let s k = str r (join path k) (get m k) in
  { key = s "key"; language = s "language"; currency = s "currency" }

(* ── Locating a path: the deepest value it reaches; a key may hold dots ── *)

let locate ~file root path =
  let fallback = Diagnostic.file ~line:1 file in
  match root with
  | None -> fallback
  | Some root ->
      let n = String.length path in
      let rec go (j : J.t) i =
        if i >= n then j
        else
          let i = if path.[i] = '.' then i + 1 else i in
          match j.value with
          | Array l when i < n && path.[i] = '[' -> (
              match String.index_from_opt path i ']' with
              | Some e -> (
                  match int_of_string_opt (String.sub path (i + 1) (e - i - 1)) with
                  | Some k when k >= 0 && k < List.length l -> go (List.nth l k) (e + 1)
                  | _ -> j)
              | None -> j)
          | Object m -> (
              (* The longest key the rest of the path starts with, ending at a separator. *)
              let fits ((k : J.key), _) =
                let len = String.length k.name in
                i + len <= n
                && String.sub path i len = k.name
                && (i + len = n || path.[i + len] = '.' || path.[i + len] = '[')
              in
              match
                List.sort
                  (fun ((a : J.key), _) ((b : J.key), _) ->
                    compare (String.length b.name) (String.length a.name))
                  (List.filter fits m)
              with
              | ((k : J.key), v) :: _ -> go v (i + String.length k.name)
              | [] -> j)
          | _ -> j
      in
      let j = if path = "" then root else go root 0 in
      J.location ~file j.span

let file = "workbook.json"

let read source =
  match J.parse ~file source with
  | Error ds ->
      Error
        ( List.map
            (fun (d : Diagnostic.t) ->
              {
                path = "";
                message = "workbook.json cannot be read: " ^ d.message;
                fix = "Fix the JSON; 'lfm skills spreadsheet' shows the format.";
              })
            ds,
          None )
  | Ok root ->
      let r = { problems = [] } in
      let m = fields r "" root workbook_fields in
      (match root.value with Object _ -> () | _ -> wrong r "" "a JSON object");
      let w =
        {
          editions = list r "editions" (edition r) (get m "editions");
          today = str r "today" (get m "today");
          words = map r "words" (fun p v -> text r p (Some v)) (get m "words");
          sheets = list r "sheets" (sheet r) (get m "sheets");
          cover = str r "cover" (get m "cover");
          datasets = map r "datasets" (dataset r) (get m "datasets");
          expect =
            map r "expect"
              (fun p (v : J.t) ->
                match v.value with
                | Object m -> List.map (fun ((k : J.key), v) -> (k.name, raw v)) m
                | _ ->
                    wrong r p "an object of cells and values";
                    [])
              (get m "expect");
        }
      in
      if r.problems = [] then Ok (w, root)
      else
        (* Fields are read in no set order: the problems go in source order. *)
        let at p = (locate ~file (Some root) p.path).at in
        Error (List.stable_sort (fun a b -> compare (at a) (at b)) (List.rev r.problems), Some root)

(* ── Validation: Go's messages ── *)

let key_ok s =
  s <> ""
  && (match s.[0] with 'a' .. 'z' -> true | _ -> false)
  && String.for_all (function 'a' .. 'z' | '0' .. '9' | '_' -> true | _ -> false) s

let bad_sheet_char c = String.contains ":\\/?*[]" c

let validate w =
  let out = ref [] in
  let fail path message fix = out := { path; message; fix } :: !out in
  let q = Text.quote in
  if w.editions = [] then
    fail "editions" "The workbook has no editions."
      {|Add at least one: "editions": [{"key": "en", "language": "en", "currency": "USD"}].|};
  let seen = Hashtbl.create 8 in
  List.iteri
    (fun i (e : edition) ->
      let path = Printf.sprintf "editions[%d]" i in
      if not (key_ok (String.map (function '-' -> '_' | c -> c) e.key)) then
        fail (path ^ ".key")
          (Printf.sprintf "Edition key %s is not lowercase letters, digits and hyphens." (q e.key))
          "Use a short key such as en or de; it names the files."
      else if Hashtbl.mem seen e.key then
        fail (path ^ ".key")
          (Printf.sprintf "Edition %s appears twice." (q e.key))
          "Give each edition its own key.";
      Hashtbl.replace seen e.key ();
      if e.language = "" then
        fail (path ^ ".language") "An edition has no language."
          "Give the language its texts are picked in, such as de.";
      if not (List.mem e.currency Locale.currencies) then
        fail (path ^ ".currency")
          (Printf.sprintf "Currency %s is not one lfm formats." (q e.currency))
          ("Use " ^ Text.list_and Locale.currencies ^ "."))
    w.editions;
  let langs = List.map (fun (e : edition) -> e.language) w.editions in
  let text path t what =
    if text_empty t then
      fail path (what ^ " is empty.") "Write it, as one text or one per language."
    else
      match text_missing t langs with
      | [] -> ()
      | missing ->
          fail path
            (Printf.sprintf "%s has no %s text." what (String.concat ", " missing))
            "Add the text for every edition's language."
  in
  let marks path hs =
    List.iteri
      (fun i (h : highlight) ->
        if not (List.mem h.style marks) then
          fail
            (Printf.sprintf "%s[%d].style" path i)
            (Printf.sprintf "Highlight style %s is unknown." (q h.style))
            "Use good, bad, warn or muted.")
      hs
  in
  if w.sheets = [] then
    fail "sheets" "The workbook has no sheets."
      "Start with a guide sheet, the inputs, and what they compute.";
  let keys = Hashtbl.create 16 and names = Hashtbl.create 16 in
  List.iteri
    (fun i s ->
      let path = Printf.sprintf "sheets[%d]" i in
      if not (key_ok s.key) then
        fail (path ^ ".key")
          (Printf.sprintf "Sheet key %s is not lowercase letters, digits and underscores." (q s.key))
          "Formulas name sheets by key, such as [log.amount]."
      else if Hashtbl.mem keys s.key then
        fail (path ^ ".key")
          (Printf.sprintf "Sheet %s appears twice." (q s.key))
          "Give each sheet its own key.";
      Hashtbl.replace keys s.key ();
      text (path ^ ".name") s.name ("Sheet " ^ s.key ^ "'s name");
      List.iter
        (fun lang ->
          let name = text_in s.name lang in
          let lower = lang ^ "/" ^ String.lowercase_ascii name in
          let len = Utf8.length name in
          (if len > max_sheet_name then
             fail (path ^ ".name")
               (Printf.sprintf "Sheet name %s has %d characters; Excel takes %d." (q name) len
                  max_sheet_name)
               "Shorten it."
           else if String.exists bad_sheet_char name then
             fail (path ^ ".name")
               (Printf.sprintf "Sheet name %s holds a character Excel refuses (: \\ / ? * [ ])."
                  (q name))
               "Remove it."
           else if String.lowercase_ascii name = "history" then
             fail (path ^ ".name") "Excel reserves the sheet name History." "Pick another name."
           else if name <> "" && (name.[0] = '\'' || name.[String.length name - 1] = '\'') then
             fail (path ^ ".name")
               (Printf.sprintf
                  "Sheet name %s starts or ends with an apostrophe, which Excel refuses." (q name))
               "Remove the apostrophe."
           else
             match Hashtbl.find_opt names lower with
             | Some other when other <> "" ->
                 fail (path ^ ".name")
                   (Printf.sprintf "Sheets %s and %s are both named %s." other s.key (q name))
                   "Give every sheet its own name in every language."
             | _ -> ());
          Hashtbl.replace names lower s.key)
        langs;
      match s.kind with
      | "guide" ->
          if s.lines = [] then
            fail (path ^ ".lines") "A guide has no lines."
              "Write what each tab does and the three steps to start.";
          List.iteri
            (fun j l ->
              if not (text_empty l) then
                text (Printf.sprintf "%s.lines[%d]" path j) l "A guide line")
            s.lines
      | "form" | "report" ->
          let cell_names = Hashtbl.create 8 in
          List.iteri
            (fun j c ->
              let cp = Printf.sprintf "%s.cells[%d]" path j in
              if c.typ <> "" && not (List.mem c.typ types) then
                fail (cp ^ ".type")
                  (Printf.sprintf "Cell type %s is unknown." (q c.typ))
                  "Use text, number, money, percent, date or enum.";
              if c.style <> "" && not (List.mem c.style styles) then
                fail (cp ^ ".style")
                  (Printf.sprintf "Cell style %s is unknown." (q c.style))
                  "Use title, heading, label, input, output, note or total.";
              if c.name <> "" && not (key_ok c.name) then
                fail (cp ^ ".name")
                  (Printf.sprintf "Cell name %s is not lowercase letters, digits and underscores."
                     (q c.name))
                  "Formulas name cells as [name].";
              if c.name <> "" && Hashtbl.mem cell_names c.name then
                fail (cp ^ ".name")
                  (Printf.sprintf "Cell name %s appears twice." (q c.name))
                  "Give each named cell its own name.";
              Hashtbl.replace cell_names c.name ();
              if s.kind = "form" && text_empty c.label then
                fail (cp ^ ".label") "A form cell has no label." "Say what the buyer enters here.";
              if not (text_empty c.label) then text (cp ^ ".label") c.label "A label";
              if not (text_empty c.text) then text (cp ^ ".text") c.text "A text";
              if c.typ = "enum" && c.from = "" && list_empty c.values then
                fail (cp ^ ".values") "An enum cell has no values and no from."
                  "List the choices, or name the column they come from.";
              if c.merge < 0 then
                fail (cp ^ ".merge")
                  (Printf.sprintf "A cell merges %d columns." c.merge)
                  "Give the columns the cell spans to the right, 1 or more, or leave merge out.";
              marks (cp ^ ".highlight") c.highlight)
            s.cells;
          List.iteri
            (fun j (ch : chart) ->
              if not (List.mem ch.ctype chart_types) then
                fail
                  (Printf.sprintf "%s.charts[%d].type" path j)
                  (Printf.sprintf "Chart type %s is unknown." (q ch.ctype))
                  "Use pie, doughnut, column, bar or line.")
            s.charts;
          if s.kind = "form" && s.charts <> [] then
            fail (path ^ ".charts") "Forms hold no charts." "Put charts on a report sheet."
      | "table" ->
          if s.rows < 1 || s.rows > max_rows then
            fail (path ^ ".rows")
              (Printf.sprintf "A table holds %d rows." s.rows)
              (Printf.sprintf
                 "Give the rows the template holds, 1 to %d; a year of daily entries is about 1000."
                 max_rows);
          if s.columns = [] then
            fail (path ^ ".columns") "A table has no columns."
              "Add the columns buyers fill and those the sheet computes.";
          let cols = Hashtbl.create 8 in
          List.iteri
            (fun j c ->
              let cp = Printf.sprintf "%s.columns[%d]" path j in
              if not (key_ok c.ckey) then
                fail (cp ^ ".key")
                  (Printf.sprintf "Column key %s is not lowercase letters, digits and underscores."
                     (q c.ckey))
                  "Formulas name columns as [sheet.column]."
              else if Hashtbl.mem cols c.ckey then
                fail (cp ^ ".key")
                  (Printf.sprintf "Column %s appears twice." (q c.ckey))
                  "Give each column its own key.";
              Hashtbl.replace cols c.ckey ();
              if not (List.mem c.ctype types) then
                fail (cp ^ ".type")
                  (Printf.sprintf "Column type %s is unknown." (q c.ctype))
                  "Use text, number, money, percent, date or enum.";
              text (cp ^ ".title") c.ctitle ("Column " ^ c.ckey ^ "'s title");
              if c.ctype = "enum" && c.cformula = "" && c.cfrom = "" && list_empty c.cvalues then
                fail (cp ^ ".values") "An enum column has no values and no from."
                  "List the choices, or name the column they come from, such as categories.name.";
              marks (cp ^ ".highlight") c.chighlight)
            s.columns
      | _ ->
          fail (path ^ ".kind")
            (Printf.sprintf "Sheet kind %s is unknown." (q s.kind))
            "Use guide, form, table or report.")
    w.sheets;
  (if w.cover <> "" then
     match List.find_opt (fun (s : sheet) -> s.key = w.cover) w.sheets with
     | None ->
         fail "cover"
           (Printf.sprintf "cover %s names no sheet." (q w.cover))
           ("Name the key of the sheet the first listing image shows: "
           ^ String.concat ", " (List.map (fun (s : sheet) -> s.key) w.sheets)
           ^ ".")
     | Some s when s.hidden ->
         fail "cover"
           (Printf.sprintf "cover %s is a hidden sheet." (q w.cover))
           "Pick a visible sheet: buyers see the cover first."
     | Some _ -> ());
  List.iter
    (fun name ->
      if not (key_ok name) then
        fail ("datasets." ^ name)
          (Printf.sprintf "Dataset name %s is not lowercase letters, digits and underscores."
             (q name))
          "Use example for the filled file; more datasets test edge cases.")
    (List.sort compare (List.map fst w.datasets));
  List.iter
    (fun name ->
      if (not (List.mem_assoc name w.datasets)) && name <> empty then
        fail ("expect." ^ name)
          (Printf.sprintf "Expectations for %s name no dataset." (q name))
          "Expect values of the datasets the workbook has, or of empty.")
    (List.sort compare (List.map fst w.expect));
  List.rev !out

(* ── Tests ── *)

let%fixture small =
  {|{"editions":[{"key":"en","language":"en","currency":"USD"}],"today":"2026-10-19","sheets":[
{"key":"data","name":"Data","kind":"table","rows":3,"columns":[{"key":"n","title":"N","type":"number"},{"key":"t","title":"T","type":"number","formula":"=[.n]*2"}],"seed":[{"n":1}]},
{"key":"calc","name":"Calc","kind":"report","cells":[{"at":"B2","formula":"=SUM([data.n])","name":"total"}]}],
"expect":{"empty":{"total":1}}}|}

let%test "a small workbook reads and validates" =
  match read small with
  | Ok (w, _) ->
      validate w = []
      && List.length w.sheets = 2
      && (List.hd w.sheets).seed = [ [ ("n", Num 1.) ] ]
      && w.expect = [ ("empty", [ ("total", Num 1.) ]) ]
  | Error _ -> false

let%test "unknown fields and wrong kinds are each a problem at their path and line" =
  let src =
    {|{"editions":[{"key":"en","language":"en","currency":"USD","colour":1}],
"sheets":[{"key":"a","name":"A","kind":"table","rows":"many"}]}|}
  in
  match read src with
  | Error (ps, root) ->
      List.map (fun p -> p.path) ps = [ "editions[0].colour"; "sheets[0].rows" ]
      && (locate ~file:"w.json" root "sheets[0].rows").at
         = Some { Diagnostic.line = 2; column = 55 }
  | Ok _ -> false

let%test "JSON that does not parse is one problem" =
  match read "{\"editions\": [" with Error ([ p ], None) -> p.path = "" | _ -> false

let%test "locate follows dotted keys and indexes, and stops at the deepest value reached" =
  let src =
    "{\"expect\": {\"example\": {\"log.amount[3]\": 5}},\n \"sheets\": [{}, {\"key\": 1}]}"
  in
  let root = Result.to_option (J.parse ~file:"w" src) in
  let line p = match (locate ~file:"w" root p).at with Some a -> a.line | None -> 0 in
  line "expect.example.log.amount[3]" = 1 && line "sheets[1].key" = 2 && line "sheets[9]" = 2

let%test "validation: Go's messages for keys, names, kinds and currencies" =
  match
    read
      {|{"editions":[{"key":"en","language":"en","currency":"JPY"}],"sheets":[
{"key":"Log","name":"History","kind":"table","rows":0,"columns":[]},
{"key":"b","name":"a:b","kind":"chart"}],"expect":{"nope":{}}}|}
  with
  | Ok (w, _) ->
      let ms = List.map (fun p -> p.message) (validate w) in
      List.mem "Currency \"JPY\" is not one lfm formats." ms
      && List.mem "Sheet key \"Log\" is not lowercase letters, digits and underscores." ms
      && List.mem "Excel reserves the sheet name History." ms
      && List.mem "A table holds 0 rows." ms
      && List.mem "Sheet kind \"chart\" is unknown." ms
      && List.mem "Expectations for \"nope\" name no dataset." ms
      && List.exists (fun m -> Text.contains m "holds a character Excel refuses") ms
  | Error _ -> false

let%test "texts pick their language, its base, English, then the first" =
  let t = By_lang [ ("fr", "F"); ("de", "D") ] in
  text_in t "de-AT" = "D"
  && text_in t "es" = "D"
  && text_in (By_lang [ ("en", "E"); ("de", "D") ]) "es" = "E"
  && text_missing t [ "de"; "en" ] = [ "en" ]
  && localized (Localized [ ("en", "Rent") ]) "en" = Str "Rent"

(* Property: any JSON, or any text, reads to a workbook or to problems; never an exception. *)
let%prop "the reader takes any input [budget 400ms: 200 random documents]" =
  Fennec_hunt_prop.forall ~count:200 ~print:Fun.id
    Fennec_hunt_prop.Gen.(
      oneof
        [
          string_size (int_range 0 200);
          map
            (fun parts -> "{" ^ String.concat "," parts ^ "}")
            (list_size (int_range 0 6)
               (oneof_list
                  [
                    {|"editions":[{"key":"en","language":"en","currency":"USD"}]|};
                    {|"sheets":[{"key":"a","kind":"table","rows":2,"columns":[{"key":"x","type":"number"}]}]|};
                    {|"sheets":7|};
                    {|"datasets":{"example":{"tables":{"a":[{"x":"y"}]},"cells":{"q":[1]}}}|};
                    {|"expect":{"example":{"a.x[1]":{"en":"y"}}}|};
                    {|"words":{"w":{"en":"W"}}|};
                    {|"today":null|};
                    {|"x":{"y":[[[]]]}|};
                  ]));
        ])
    (fun src ->
      match read src with
      | Ok (w, _) ->
          ignore (validate w);
          true
      | Error _ -> true)

let%test "cover names a visible sheet" =
  let with_cover c =
    Printf.sprintf
      {|{"editions": [{"key": "en", "language": "en", "currency": "USD"}], "cover": "%s", "sheets": [{"key": "a", "name": "A", "kind": "guide", "lines": ["x"]}, {"key": "h", "name": "H", "kind": "guide", "hidden": true, "lines": ["x"]}]}|}
      c
  in
  let problems c =
    match read (with_cover c) with
    | Ok (w, _) -> List.filter (fun p -> p.path = "cover") (validate w)
    | Error _ -> [ { path = "read"; message = ""; fix = "" } ]
  in
  problems "a" = []
  && (match problems "nope" with [ p ] -> Text.contains p.message "names no sheet" | _ -> false)
  && match problems "h" with [ p ] -> Text.contains p.message "hidden" | _ -> false
