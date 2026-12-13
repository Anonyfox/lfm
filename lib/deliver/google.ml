type app = Docs | Sheets | Slides

let name = function Docs -> "Google Docs" | Sheets -> "Google Sheets" | Slides -> "Google Slides"

let prefix = function
  | Docs -> "https://docs.google.com/document/d/"
  | Sheets -> "https://docs.google.com/spreadsheets/d/"
  | Slides -> "https://docs.google.com/presentation/d/"

(* A document id: 20 or more of Google's id characters, then the end, a path, a query or a
   fragment. *)
let copy_link app raw =
  let prefix = prefix app in
  match Lfm_base.Text.drop_prefix ~prefix (String.trim raw) with
  | None -> None
  | Some rest ->
      let ok = function 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' | '-' -> true | _ -> false in
      let n = String.length rest in
      let rec run k = if k < n && ok rest.[k] then run (k + 1) else k in
      let k = run 0 in
      if k >= 20 && (k = n || match rest.[k] with '/' | '?' | '#' -> true | _ -> false) then
        Some (prefix ^ String.sub rest 0 k ^ "/copy")
      else None

let%test
    "a master's address in any form becomes its copy link; another app's or a mangled id does not" =
  let id = "1AbCdEfGhIjKlMnOpQrStUvWxYz" in
  copy_link Sheets ("https://docs.google.com/spreadsheets/d/" ^ id ^ "/edit#gid=0")
  = Some ("https://docs.google.com/spreadsheets/d/" ^ id ^ "/copy")
  && copy_link Docs (" https://docs.google.com/document/d/" ^ id)
     = Some ("https://docs.google.com/document/d/" ^ id ^ "/copy")
  && copy_link Slides ("https://docs.google.com/presentation/d/" ^ id ^ "?usp=sharing") <> None
  && copy_link Docs ("https://docs.google.com/spreadsheets/d/" ^ id ^ "/edit") = None
  && copy_link Docs "https://docs.google.com/document/d/short/edit" = None
  && copy_link Docs ("https://docs.google.com/document/d/" ^ id ^ "!x") = None
  && copy_link Docs ("http://docs.google.com/document/d/" ^ id) = None
  && copy_link Sheets "" = None
