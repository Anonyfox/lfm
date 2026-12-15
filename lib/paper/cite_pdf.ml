open Lfm_base
open Cite_fields

(* ── PDF metadata: the Info dictionary and XMP, in plain or deflated object streams ── *)

let utf16be s =
  let b = Buffer.create (String.length s) in
  let n = String.length s in
  let i = ref 0 in
  while !i + 1 < n do
    let d = String.get_utf_16be_uchar s !i in
    Buffer.add_utf_8_uchar b (Uchar.utf_decode_uchar d);
    i := !i + max 2 (Uchar.utf_decode_length d)
  done;
  Buffer.contents b

(* PDFDocEncoding's characters from 0x80 to 0x9E; the rest of it is Latin-1. *)
let pdf_doc =
  [|
    0x2022;
    0x2020;
    0x2021;
    0x2026;
    0x2014;
    0x2013;
    0x0192;
    0x2044;
    0x2039;
    0x203A;
    0x2212;
    0x2030;
    0x201E;
    0x201C;
    0x201D;
    0x2018;
    0x2019;
    0x201A;
    0x2122;
    0xFB01;
    0xFB02;
    0x0141;
    0x0152;
    0x0160;
    0x0178;
    0x017D;
    0x0131;
    0x0142;
    0x0153;
    0x0161;
    0x017E;
  |]

(* PDFDocEncoding, UTF-16BE behind its byte-order mark, UTF-8 behind its own. *)
let pdf_text s =
  if String.length s >= 2 && s.[0] = '\xfe' && s.[1] = '\xff' then
    utf16be (String.sub s 2 (String.length s - 2))
  else if String.length s >= 3 && String.sub s 0 3 = "\xef\xbb\xbf" then
    String.sub s 3 (String.length s - 3)
  else
    let b = Buffer.create (String.length s) in
    String.iter
      (fun c ->
        let k = Char.code c in
        Buffer.add_utf_8_uchar b
          (Uchar.of_int (if k >= 0x80 && k <= 0x9e then pdf_doc.(k - 0x80) else k)))
      s;
    Buffer.contents b

(* The string after [key] in a dictionary: (literal) with its escapes, or <hex>. *)
let pdf_string body key =
  let n = String.length body in
  let rec find from =
    match Text.find ~from body key with
    | None -> None
    | Some k ->
        let i = ref (k + String.length key) in
        if
          !i < n
          && ((body.[!i] >= 'a' && body.[!i] <= 'z') || (body.[!i] >= 'A' && body.[!i] <= 'Z'))
        then find !i
        else (
          while !i < n && (body.[!i] = ' ' || body.[!i] = '\n' || body.[!i] = '\r') do
            incr i
          done;
          if !i >= n then None
          else if body.[!i] = '(' then (
            let b = Buffer.create 64 in
            let depth = ref 1 in
            incr i;
            while !i < n && !depth > 0 do
              let c = body.[!i] in
              if c = '\\' && !i + 1 < n then (
                let e = body.[!i + 1] in
                (match e with
                | 'n' -> Buffer.add_char b '\n'
                | 'r' -> Buffer.add_char b '\r'
                | 't' -> Buffer.add_char b '\t'
                | 'b' | 'f' -> ()
                | '0' .. '7' ->
                    let j = ref (!i + 1) and v = ref 0 in
                    while !j < n && !j < !i + 4 && body.[!j] >= '0' && body.[!j] <= '7' do
                      v := (!v * 8) + Char.code body.[!j] - 48;
                      incr j
                    done;
                    Buffer.add_char b (Char.chr (!v land 255));
                    i := !j - 2
                | '\n' | '\r' -> ()
                | c -> Buffer.add_char b c);
                i := !i + 2)
              else (
                if c = '(' then incr depth else if c = ')' then decr depth;
                if !depth > 0 then Buffer.add_char b c;
                incr i)
            done;
            Some (pdf_text (Buffer.contents b)))
          else if body.[!i] = '<' && !i + 1 < n && body.[!i + 1] <> '<' then
            let e = Option.value ~default:n (String.index_from_opt body !i '>') in
            let hex =
              String.concat "" (String.split_on_char ' ' (String.sub body (!i + 1) (e - !i - 1)))
            in
            let hex = if String.length hex mod 2 = 1 then hex ^ "0" else hex in
            match
              String.init
                (String.length hex / 2)
                (fun k -> Char.chr (int_of_string ("0x" ^ String.sub hex (k * 2) 2)))
            with
            | s -> Some (pdf_text s)
            | exception _ -> None
          else find !i)
  in
  find 0

(* An XMP element's text: <dc:title><rdf:Alt><rdf:li …>Text</rdf:li>… or <xmp:CreateDate>2023…. *)
let xmp body name =
  match tag body name with
  | None -> []
  | Some (inner, _) -> (
      match tags inner "rdf:li" with [] -> [ clean inner ] | lis -> List.map clean lis)

let of_pdf pdf =
  let xmp_text, info = Pdf_objects.pdf_metadata pdf in
  let junk t =
    let l = String.lowercase_ascii (String.trim t) in
    l = "" || l = "untitled"
    || List.exists
         (fun x -> String.ends_with ~suffix:x l)
         [ ".doc"; ".docx"; ".pdf"; ".indd"; ".pptx"; ".odt"; ".rtf" ]
    || String.starts_with ~prefix:"microsoft word" l
  in
  let li name = List.filter (fun t -> t <> "") (xmp xmp_text name) in
  let title =
    match List.find_opt (fun t -> not (junk t)) (li "dc:title") with
    | Some t -> t
    | None -> ( match pdf_string info "/Title" with Some t when not (junk t) -> clean t | _ -> "")
  in
  let date =
    match
      li "prism:publicationDate" @ li "prism:coverDate" @ li "dc:date" @ li "xmp:CreateDate"
    with
    | d :: _ -> d
    | [] -> Option.value ~default:"" (pdf_string info "/CreationDate")
  in
  let authors =
    match li "dc:creator" with
    | _ :: _ as l -> List.map split_name l
    | [] -> (
        match pdf_string info "/Author" with
        | Some a when String.trim a <> "" ->
            List.map
              (fun x -> split_name (String.trim x))
              (List.filter (fun x -> String.trim x <> "") (String.split_on_char ';' a))
        | _ -> [])
  in
  let publisher = match li "dc:publisher" with p :: _ -> p | [] -> "" in
  {
    m_title = title;
    m_year = year_in date;
    m_authors = authors;
    m_publisher = publisher;
    m_report = true;
    m_text =
      Refs.fold
        (String.concat " "
           (List.filter_map Fun.id
              [ Some title; pdf_string info "/Subject"; pdf_string info "/Keywords" ]));
  }
