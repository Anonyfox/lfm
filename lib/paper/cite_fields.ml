open Lfm_base

let digits s = s <> "" && String.for_all (fun c -> c >= '0' && c <= '9') s

(* Markup out of a title (Crossref's <i>, <sub>), entities decoded, white space collapsed. *)
let entities s =
  if not (String.contains s '&') then s
  else
    let n = String.length s in
    let b = Buffer.create n in
    let i = ref 0 in
    while !i < n do
      if s.[!i] = '&' then (
        match String.index_from_opt s !i ';' with
        | Some e when e - !i <= 10 -> (
            let name = String.sub s (!i + 1) (e - !i - 1) in
            let code =
              match name with
              | "amp" -> Some 38
              | "lt" -> Some 60
              | "gt" -> Some 62
              | "quot" -> Some 34
              | "apos" -> Some 39
              | _ when String.length name > 1 && name.[0] = '#' -> (
                  let num = String.sub name 1 (String.length name - 1) in
                  match
                    if num <> "" && (num.[0] = 'x' || num.[0] = 'X') then
                      int_of_string_opt ("0x" ^ String.sub num 1 (String.length num - 1))
                    else int_of_string_opt num
                  with
                  | Some c when Uchar.is_valid c && c > 0 -> Some c
                  | _ -> None)
              | _ -> None
            in
            match code with
            | Some c ->
                Buffer.add_utf_8_uchar b (Uchar.of_int c);
                i := e + 1
            | None ->
                Buffer.add_char b '&';
                incr i)
        | _ ->
            Buffer.add_char b '&';
            incr i)
      else (
        Buffer.add_char b s.[!i];
        incr i)
    done;
    Buffer.contents b

let clean s =
  let n = String.length s in
  let b = Buffer.create n in
  let depth = ref false in
  String.iter
    (fun c ->
      if c = '<' then depth := true
      else if c = '>' && !depth then depth := false
      else if not !depth then
        Buffer.add_char b (if c = '\n' || c = '\t' || c = '\r' then ' ' else c))
    s;
  entities (Buffer.contents b)
  |> String.split_on_char ' '
  |> List.filter (( <> ) "")
  |> String.concat " "

let assoc k = function `Assoc l -> List.assoc_opt k l | _ -> None
let str k j = match assoc k j with Some (`String s) -> s | _ -> ""

let first_str k j =
  match assoc k j with Some (`List (`String s :: _)) -> s | Some (`String s) -> s | _ -> ""

let list k j = match assoc k j with Some (`List l) -> l | _ -> []

let int_of (j : Json.t) =
  match j with
  | `Int i -> Some i
  | `Float f -> Some (int_of_float f)
  | `String s -> int_of_string_opt s
  | _ -> None

(* Given Family: the last word is the family name. *)
let split_name full : Lock.author =
  let full = clean full in
  match String.rindex_opt full ' ' with
  | Some k ->
      { family = String.sub full (k + 1) (String.length full - k - 1); given = String.sub full 0 k }
  | None -> { family = full; given = "" }

(* The text of the first <tag>…</tag> in [s] from [from], and the index after it. *)
let tag ?(from = 0) s name =
  match Text.find ~from s ("<" ^ name) with
  | None -> None
  | Some a -> (
      match String.index_from_opt s a '>' with
      | None -> None
      | Some gt -> (
          if gt > 0 && s.[gt - 1] = '/' then Some ("", gt + 1)
          else
            let close = "</" ^ name ^ ">" in
            match Text.find ~from:gt s close with
            | Some e -> Some (String.sub s (gt + 1) (e - gt - 1), e + String.length close)
            | None -> None))

let rec tags ?(from = 0) s name =
  match tag ~from s name with Some (t, e) -> t :: tags ~from:e s name | None -> []

(* ── Reports, standards and web pages ── *)

(* What a fetched document states about itself. *)
type meta = {
  m_title : string;
  m_year : int;
  m_authors : Lock.author list;
  m_publisher : string;
  m_report : bool;  (** A report rather than a web page: a PDF, or a page that says it is one. *)
  m_text : string;  (** Its readable text, folded: what a supplied value is confirmed against. *)
}

(* The first year (1800 to 2199) in a date as written: 2023-02-21, D:20230221, 21 February 2023. *)
let year_in s =
  let n = String.length s in
  let rec go i =
    if i + 4 > n then 0
    else
      let w = String.sub s i 4 in
      let before = i = 0 || not (s.[i - 1] >= '0' && s.[i - 1] <= '9') in
      if
        before && digits w
        && ((w.[0] = '1' && w.[1] = '8')
           || (w.[0] = '1' && w.[1] = '9')
           || (w.[0] = '2' && (w.[1] = '0' || w.[1] = '1')))
      then int_of_string w
      else go (i + 1)
  in
  go 0

let organisation name : Lock.author = { family = clean name; given = "" }

let strip_prefix prefixes s =
  match List.find_opt (fun p -> String.starts_with ~prefix:p s) prefixes with
  | Some p -> String.sub s (String.length p) (String.length s - String.length p)
  | None -> s

(* 2101.00001v2 → 2101.00001. *)
