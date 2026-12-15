type t = Book | Paper | Printable | Spreadsheet | Document | Deck | Bundle

let all = [ Book; Paper; Printable; Spreadsheet; Document; Deck; Bundle ]

let name = function
  | Book -> "book"
  | Paper -> "paper"
  | Printable -> "printable"
  | Spreadsheet -> "spreadsheet"
  | Document -> "document"
  | Deck -> "deck"
  | Bundle -> "bundle"

let of_name s = List.find_opt (fun k -> name k = s) all

let of_id id =
  List.find_opt
    (fun kind ->
      let k = name kind in
      id = k
      ||
      let p = k ^ "-" in
      String.starts_with ~prefix:p id
      && Path.readable (String.sub id (String.length p) (String.length id - String.length p)))
    all

let unit_name = function
  | Book | Paper | Printable -> "page"
  | Spreadsheet -> "formula"
  | Document -> "document"
  | Deck -> "slide"
  | Bundle -> "file"

let%test "ordered wire names and edition counts are independent of product suffixes" =
  List.map (fun k -> (name k, unit_name k ^ "s")) all
  = [
      ("book", "pages");
      ("paper", "pages");
      ("printable", "pages");
      ("spreadsheet", "formulas");
      ("document", "documents");
      ("deck", "slides");
      ("bundle", "files");
    ]
  && List.for_all
       (fun k ->
         of_id (name k) = Some k
         && of_id (name k ^ "-sample") = Some k
         && of_id (name k ^ "-") = None
         && of_id (name k ^ "s") = None)
       all
