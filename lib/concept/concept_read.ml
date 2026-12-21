(* Small readers of concept.md's cells and lines, shared by the section and deliverable checks. *)
open Lfm_base
module Day = Lfm_base.Day

(* Phrases in quotes at the start of a text, separated only by spaces, commas or semicolons: what
   follows is explanation. Any quote mark opens a phrase, and the next one closes it. *)
let quoted text =
  let n = String.length text in
  let mark i =
    if i >= n then None
    else
      let c = Utf8.code text i and l = Utf8.size text i in
      if Utf8.quote_mark c then Some l else None
  in
  let rec next_mark j =
    if j >= n then None else match mark j with Some l -> Some (j, l) | None -> next_mark (j + 1)
  in
  let rec go i acc =
    let rec skip j =
      if j < n && (text.[j] = ' ' || text.[j] = '\t' || text.[j] = ',' || text.[j] = ';') then
        skip (j + 1)
      else j
    in
    let i = skip i in
    match mark i with
    | None -> List.rev acc
    | Some l -> (
        match next_mark (i + l) with
        | Some (j, l') when j > i + l ->
            go (j + l') (String.trim (String.sub text (i + l) (j - i - l)) :: acc)
        | _ -> List.rev acc)
  in
  List.filter (( <> ) "") (go 0 [])

(* Words that never appear in a font family: the cell explains instead of naming a stack. *)
let prose_words =
  [ "then"; "or"; "and"; "at"; "with"; "for"; "in"; "as"; "on"; "plus"; "fallback"; "via"; "the" ]

let prose stack =
  List.find_opt
    (fun name ->
      let name = String.trim name in
      let unq = String.trim (String.map (fun c -> if c = '"' || c = '\'' then ' ' else c) name) in
      let words = List.filter (( <> ) "") (String.split_on_char ' ' unq) in
      List.length words > 5 || List.exists (fun w -> List.mem w prose_words) words)
    (String.split_on_char ',' stack)
  |> Option.map String.trim

(* "<shape, corners …>": a template placeholder left in. *)
let placeholder line =
  let n = String.length line in
  let rec scan i =
    match String.index_from_opt line i '<' with
    | None -> None
    | Some a -> (
        match String.index_from_opt line (a + 1) '>' with
        | None -> None
        | Some b ->
            let inner = String.sub line (a + 1) (b - a - 1) in
            if (not (String.contains inner '<')) && Text.contains inner "\xe2\x80\xa6" then
              Some (String.sub line a (b - a + 1))
            else if b + 1 < n then scan (a + 1)
            else None)
  in
  scan 0

let hex_value s =
  let n = String.length s in
  (n = 4 || n = 7)
  && s.[0] = '#'
  && String.for_all
       (fun c -> (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'))
       (String.sub s 1 (n - 1))

(* "2026-10-18: …": a real day, then the entry. *)
let dated s =
  String.length s >= 13
  && Day.parse (String.sub s 0 10) <> None
  && s.[10] = ':'
  && s.[11] = ' '
  && not (Text.is_space s.[12])

(* The targets of relative Markdown links: "[text](target)". *)
let local_links text =
  let n = String.length text in
  let rec go i acc =
    match String.index_from_opt text i '[' with
    | None -> List.rev acc
    | Some a -> (
        match String.index_from_opt text a ']' with
        | Some b
          when b + 1 < n
               && text.[b + 1] = '('
               && not (String.contains (String.sub text a (b - a)) '\n') -> (
            match String.index_from_opt text (b + 2) ')' with
            | Some e ->
                let target = String.sub text (b + 2) (e - b - 2) in
                if target <> "" && not (String.exists (fun c -> c = '(' || Text.is_space c) target)
                then go (e + 1) (target :: acc)
                else go (b + 1) acc
            | None -> List.rev acc)
        | _ -> go (a + 1) acc)
  in
  go 0 []

(* A link target as a local path: [None] for web links, [Some (Error ())] for paths that leave the
   folder, [Some (Ok path)] for a relative file. *)
let local_path target =
  let has_scheme =
    match String.index_opt target ':' with
    | Some i ->
        i > 0
        && String.for_all
             (fun c ->
               (c >= 'a' && c <= 'z')
               || (c >= 'A' && c <= 'Z')
               || (c >= '0' && c <= '9')
               || c = '+' || c = '-' || c = '.')
             (String.sub target 0 i)
    | None -> false
  in
  if has_scheme || String.starts_with ~prefix:"//" target then None
  else
    let cut c s = match String.index_opt s c with Some i -> String.sub s 0 i | None -> s in
    let path = Href.percent_decode (cut '?' (cut '#' target)) in
    if path = "" then None
    else
      let parts = String.split_on_char '/' path in
      if String.starts_with ~prefix:"/" path || List.mem ".." parts then Some (Error ())
      else Some (Ok path)

(* ── Tests ── *)

let%test "a changelog date is a real day" =
  dated "2026-10-18: first concept"
  && (not (dated "2026-13-45: first concept"))
  && (not (dated "2026-02-30: first concept"))
  && not (dated "2026-10-18:  first concept")

let%test "quoted phrases stop where the explanation starts" =
  quoted {|"full-text body search"; say "FTS5 local search"|} = [ "full-text body search" ]
  && quoted
       "\xe2\x80\x9cfull-text body search\xe2\x80\x9d V030; say \xe2\x80\x9cFTS5 local \
        search\xe2\x80\x9d"
     = [ "full-text body search" ]
  && List.length (quoted "\"one\", \xe2\x80\x9ctwo\xe2\x80\x9d; \"three\" V030") = 3
  && quoted "\xe2\x80\x9eeins\xe2\x80\x9c, \xc2\xabdeux\xc2\xbb sagt man" = [ "eins"; "deux" ]
