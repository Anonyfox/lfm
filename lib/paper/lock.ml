open Lfm_base

type author = { family : string; given : string }

type record = {
  key : string;
  source : string;
  doi : string;
  arxiv : string;
  title : string;
  authors : author list;
  year : int;
  container : string;
  typ : string;
  retracted : bool;
  fetched : string;
}

let file = "references.lock"

let json r : Json.t =
  `Assoc
    [
      ("source", `String r.source);
      ("doi", `String r.doi);
      ("arxiv", `String r.arxiv);
      ("title", `String r.title);
      ( "authors",
        `List
          (List.map
             (fun a -> `Assoc [ ("family", `String a.family); ("given", `String a.given) ])
             r.authors) );
      ("year", `Int r.year);
      ("container", `String r.container);
      ("type", `String r.typ);
      ("retracted", `Bool r.retracted);
      ("fetched", `String r.fetched);
    ]

let to_string records =
  let sorted = List.sort (fun a b -> compare a.key b.key) records in
  let b = Buffer.create 1024 in
  Buffer.add_string b "{";
  List.iteri
    (fun i r ->
      Buffer.add_string b (if i = 0 then "\n  " else ",\n  ");
      Json.escape b r.key;
      Buffer.add_string b ": ";
      Buffer.add_string b (Json.to_string (json r)))
    sorted;
  Buffer.add_string b (if sorted = [] then "}\n" else "\n}\n");
  Buffer.contents b

let str l k = match List.assoc_opt k l with Some (`String s) -> s | _ -> ""

let record key (v : Json.t) =
  match v with
  | `Assoc l ->
      let authors =
        match List.assoc_opt "authors" l with
        | Some (`List xs) ->
            List.filter_map
              (function
                | `Assoc a -> Some { family = str a "family"; given = str a "given" } | _ -> None)
              xs
        | _ -> []
      in
      Ok
        {
          key;
          source = str l "source";
          doi = str l "doi";
          arxiv = str l "arxiv";
          title = str l "title";
          authors;
          year = (match List.assoc_opt "year" l with Some (`Int y) -> y | _ -> 0);
          container = str l "container";
          typ = str l "type";
          retracted = (match List.assoc_opt "retracted" l with Some (`Bool b) -> b | _ -> false);
          fetched = str l "fetched";
        }
  | _ -> Error (Printf.sprintf "the record of %s is not an object" (Text.quote key))

let parse text =
  if String.trim text = "" then Ok []
  else
    match Json.of_string text with
    | Error e -> Error ("it is not JSON: " ^ e)
    | Ok (`Assoc l) ->
        List.fold_left
          (fun acc (k, v) ->
            match (acc, record k v) with
            | Ok rs, Ok r -> Ok (r :: rs)
            | (Error _ as e), _ -> e
            | _, Error e -> Error e)
          (Ok []) l
        |> Result.map List.rev
    | Ok _ -> Error "it is not an object of records by key"

let find records ~key ~doi ~arxiv =
  match List.find_opt (fun r -> r.key = key) records with
  | Some r -> Some r
  | None -> (
      let doi = String.lowercase_ascii doi in
      match
        if doi = "" then None
        else List.find_opt (fun r -> String.lowercase_ascii r.doi = doi) records
      with
      | Some r -> Some r
      | None -> if arxiv = "" then None else List.find_opt (fun r -> r.arxiv = arxiv) records)

let add records r = List.filter (fun x -> x.key <> r.key) records @ [ r ]

let%fixture sample =
  {
    key = "smith2020deep";
    source = "crossref";
    doi = "10.1000/xyz";
    arxiv = "";
    title = "Deep \"things\"";
    authors = [ { family = "Smith"; given = "Ann" } ];
    year = 2020;
    container = "Journal";
    typ = "article";
    retracted = false;
    fetched = "2026-12-13";
  }

let%test "a lock reads back as written, one record a line, by key" =
  let other = { sample with key = "abel2019"; doi = ""; arxiv = "1901.00001" } in
  let text = to_string [ sample; other ] in
  List.length (String.split_on_char '\n' text) = 5
  && parse text = Ok [ other; sample ]
  && parse "" = Ok []
  && parse (to_string []) = Ok []

let%test "a broken lock says what is wrong; records are found by key, DOI or arXiv id" =
  Result.is_error (parse "[1]")
  && Result.is_error (parse "{\"a\": 1}")
  && Result.is_error (parse "{")
  && find [ sample ] ~key:"x" ~doi:"10.1000/XYZ" ~arxiv:"" = Some sample
  && find [ sample ] ~key:"x" ~doi:"" ~arxiv:"" = None
