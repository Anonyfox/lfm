open Lfm_base

let copy_link raw =
  match Text.drop_prefix ~prefix:"https://docs.google.com/spreadsheets/d/" raw with
  | None -> None
  | Some rest ->
      let id =
        match String.index_opt rest '/' with Some i -> String.sub rest 0 i | None -> rest
      in
      let id_ok =
        String.length id >= 20
        && String.for_all
             (function 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' | '-' -> true | _ -> false)
             id
      in
      if id_ok && (String.length rest = String.length id || rest.[String.length id] = '/') then
        Some ("https://docs.google.com/spreadsheets/d/" ^ id ^ "/copy")
      else None

let%test "an address becomes its copy link; anything else is no link" =
  copy_link "https://docs.google.com/spreadsheets/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/edit#gid=0"
  = Some "https://docs.google.com/spreadsheets/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/copy"
  && copy_link "https://docs.google.com/document/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/edit" = None
  && copy_link "https://docs.google.com/spreadsheets/d/short/edit" = None
