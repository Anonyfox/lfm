(* concept.md (section 12): fixed sections in a fixed order, free content inside them. The headings
   guarantee every decision is made; the words are the author's. Decisions cite research by ID: V012
   and P003 for a page's research, SV012 and SP003 for its site's. A site root's concept.md holds the
   sections the whole site shares; a page's concept inherits each section it omits. *)
open Lfm_base

let file = "concept.md"

type spec = { name : string; optional : bool }

let sections =
  List.map
    (fun (name, optional) -> { name; optional })
    [ ("Diagnosis", true); ("Voices", false); ("Buyer", false); ("Decision path", false);
      ("Mechanism", false); ("Offer", false); ("Facts", false); ("Axes", false); ("Sparks", false);
      ("Directions", false); ("Concept", false); ("Spine", false); ("Palette", false); ("Type", false);
      ("Form", false); ("Imagery", false); ("Motion", false); ("Copy", false); ("Qualities", true);
      ("Changelog", true) ]
[@@ocamlformat "disable"]

type line = { n : int; text : string }

type section = {
  name : string;
  file : string;  (** The concept.md it was written in: the page's or the site's. *)
  line : int;
  lines : line list;  (** Non-empty lines, without the heading. *)
}

type t = { title : string; order : section list }
type problem = { file : string; line : int; message : string; hint : string }

let find t name = List.find_opt (fun (s : section) -> s.name = name) t.order

(* ── Citations: V012, P003, SV012, SP003 as whole words ── *)

let word c = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c = '_'

let citations text =
  let n = String.length text in
  let out = ref [] in
  let i = ref 0 in
  while !i < n do
    let start = !i in
    if start > 0 && word text.[start - 1] then incr i
    else
      let j = if text.[start] = 'S' then start + 1 else start in
      if j < n && (text.[j] = 'V' || text.[j] = 'P') then (
        let k = ref (j + 1) in
        while !k < n && text.[!k] >= '0' && text.[!k] <= '9' do incr k done;
        let digits = !k - j - 1 in
        if digits >= 3 && digits <= 6 && (!k = n || not (word text.[!k])) then (
          out := String.sub text start (!k - start) :: !out;
          i := !k)
        else incr i)
      else incr i
  done;
  List.rev !out
[@@ocamlformat "disable"]

(* A voice ID (V, SV) or a peer ID (P, SP). *)
let is_voice id = id.[0] = 'V' || (id.[0] = 'S' && id.[1] = 'V')

let ids text kind =
  List.fold_left
    (fun acc id ->
      if kind = `Voice = is_voice id && not (List.mem id acc) then acc @ [ id ] else acc)
    [] (citations text)

(* ── Parsing ── *)

let preview s =
  let s = String.trim s in
  if Utf8.length s > 60 then Utf8.sub s 0 60 ^ "\xe2\x80\xa6" else s

let quote s = "\"" ^ preview s ^ "\""

let rstrip s =
  let n = ref (String.length s) in
  while !n > 0 && (s.[!n - 1] = ' ' || s.[!n - 1] = '\t') do
    decr n
  done;
  String.sub s 0 !n

(* One concept.md: its sections in the format's order. [whole] says whether this file must hold every
   required section itself: a page's concept merged with its site's is judged merged. *)
let parse ~file:path ?(title = "# Concept: ") ?(placeholder = "<project>") ?(specs = sections) text =
  let problems = ref [] in
  let add line message hint = problems := { file = path; line; message; hint } :: !problems in
  let ls = Array.of_list (String.split_on_char '\n' (let t = Text.replace_all text ~sub:"\r\n" ~by:"\n" in if String.ends_with ~suffix:"\n" t then String.sub t 0 (String.length t - 1) else t)) in
  let doc_title =
    match Text.drop_prefix ~prefix:title ls.(0) with
    | Some name when String.trim name <> "" -> String.trim name
    | _ -> add 1 ("The file must start with \"" ^ title ^ placeholder ^ "\".") "Restore the title line."; ""
  in
  let index name = let rec go i = function [] -> None | (s : spec) :: r -> if s.name = name then Some i else go (i + 1) r in go 0 specs in
  let order = ref [] and current = ref None and last = ref (-1) in
  let close () = match !current with Some s -> order := { s with lines = List.rev s.lines } :: !order; current := None | None -> () in
  for i = 1 to Array.length ls - 1 do
    let line = rstrip ls.(i) and n = i + 1 in
    match Text.drop_prefix ~prefix:"## " line with
    | Some name -> (
        close ();
        let name = String.trim name in
        match index name with
        | None -> add n ("Unknown section " ^ quote name ^ ".") "Use only the sections of the format, in order; put this content into the closest one."
        | Some _ when List.exists (fun (s : section) -> s.name = name) !order ->
            add n ("Section " ^ name ^ " appears twice.") "Merge both into one section."
        | Some k ->
            if k < !last then add n ("Section " ^ name ^ " is out of order.") "Keep the sections in the order of the format.";
            last := k;
            current := Some { name; file = path; line = n; lines = [] })
    | None ->
        if String.trim line = "" then ()
        else (
          match !current with
          | Some s -> current := Some { s with lines = { n; text = line } :: s.lines }
          | None -> add n ("Text outside any section: " ^ preview line) "Move it under the section it belongs to.")
  done;
  close ();
  ({ title = doc_title; order = List.rev !order }, List.rev !problems, Array.length ls)
[@@ocamlformat "disable"]

(* Every required section, in a concept judged whole. *)
let missing ?(specs = sections) t ~file:path ~last_line =
  List.filter_map
    (fun (s : spec) ->
      if s.optional || find t s.name <> None then None
      else
        Some
          {
            file = path;
            line = last_line;
            message = "Missing section " ^ s.name ^ ".";
            hint = "Every decision needs its section; write it even if the answer is short.";
          })
    specs

(* A page's concept over its site's: each section the page writes replaces the site's whole, each it
   omits is the site's, in the format's order. *)
let merge ~site page =
  let pick (sp : spec) =
    match find page sp.name with Some s -> Some s | None -> find site sp.name
  in
  { title = page.title; order = List.filter_map pick sections }

(* ── Reading a section ── *)

let list_item line =
  match Text.drop_prefix ~prefix:"- " line with
  | Some rest -> Some (String.trim rest)
  | None ->
      let n = String.length line in
      let rec digits i =
        if i < n && line.[i] >= '0' && line.[i] <= '9' then digits (i + 1) else i
      in
      let d = digits 0 in
      if d > 0 && d + 1 < n && line.[d] = '.' && line.[d + 1] = ' ' then
        Some (String.trim (String.sub line (d + 2) (n - d - 2)))
      else None

(* List items, continuation lines (two spaces in) joined. *)
let items (s : section) =
  List.fold_left
    (fun acc (l : line) ->
      match list_item l.text with
      | Some t -> acc @ [ { n = l.n; text = t } ]
      | None -> (
          match List.rev acc with
          | last :: rest when String.starts_with ~prefix:"  " l.text ->
              List.rev ({ last with text = last.text ^ " " ^ String.trim l.text } :: rest)
          | _ -> acc))
    [] s.lines

(* The first line of the item at line [n], without marker and continuation. *)
let head (s : section) n =
  match List.find_opt (fun (l : line) -> l.n = n) s.lines with
  | Some l -> Option.value (list_item l.text) ~default:""
  | None -> ""

let numbered (s : section) =
  List.for_all
    (fun (l : line) ->
      match list_item l.text with
      | Some _ -> not (String.starts_with ~prefix:"- " l.text)
      | None -> true)
    s.lines

let text (s : section) = String.concat "\n" (List.map (fun (l : line) -> l.text) s.lines)

type row = { rn : int; cells : string list }

let cells line =
  let inner =
    let s = line in
    let s = if String.starts_with ~prefix:"|" s then String.sub s 1 (String.length s - 1) else s in
    if String.ends_with ~suffix:"|" s then String.sub s 0 (String.length s - 1) else s
  in
  List.map String.trim (String.split_on_char '|' inner)

(* The data rows of the section's table, and whether its header is [columns]. *)
let table (s : section) columns =
  let rows, header =
    List.fold_left
      (fun (rows, header) (l : line) ->
        if not (String.starts_with ~prefix:"|" l.text) then (rows, header)
        else
          let cs = cells l.text in
          if String.for_all (fun c -> c = '-' || c = ':' || c = ' ') (String.concat "" cs) then
            (rows, header)
          else if
            (not header) && rows = []
            && List.length cs = List.length columns
            && List.for_all2 Text.equal_ci cs columns
          then (rows, true)
          else (rows @ [ { rn = l.n; cells = cs } ], header))
      ([], false) s.lines
  in
  (rows, header)

(* The value of a "Label: value" line, and its line. *)
let field (s : section) label =
  List.find_map
    (fun (l : line) ->
      let t = Option.value (Text.drop_prefix ~prefix:"- " l.text) ~default:l.text in
      Option.map (fun v -> (String.trim v, l.n)) (Text.drop_prefix ~prefix:(label ^ ": ") t))
    s.lines
[@@ocamlformat "disable"]
