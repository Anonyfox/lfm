open Lfm_base

type id = Doi of string | Arxiv of string

type work = {
  source : string;
  doi : string;
  arxiv : string;
  title : string;
  authors : Lock.author list;
  year : int;
  container : string;
  typ : string;
  volume : string;
  issue : string;
  pages : string;
  publisher : string;
  url : string;
  retracted : bool;
}

type error =
  | Unknown of string
  | Not_found of string
  | Offline of string
  | Broken of string
  | Retracted of work

type fetch = string -> (string, [ `Status of int | `Failed of string ]) result
type outcome = { cite_key : string; added : bool; bib : string; lock : string; work : work }

(* ── Identifiers ── *)

let digits s = s <> "" && String.for_all (fun c -> c >= '0' && c <= '9') s

let strip_prefix prefixes s =
  match List.find_opt (fun p -> String.starts_with ~prefix:p s) prefixes with
  | Some p -> String.sub s (String.length p) (String.length s - String.length p)
  | None -> s

(* 2101.00001v2 → 2101.00001. *)
let unversioned id =
  match String.rindex_opt id 'v' with
  | Some k when k > 0 && digits (String.sub id (k + 1) (String.length id - k - 1)) ->
      String.sub id 0 k
  | _ -> id

let arxiv_id s =
  let s = unversioned s in
  match String.split_on_char '.' s with
  | [ a; b ]
    when String.length a = 4 && digits a && (String.length b = 4 || String.length b = 5) && digits b
    ->
      Some s
  | _ -> (
      (* hep-th/9901001, math.GT/0309136 *)
      match String.split_on_char '/' s with
      | [ a; b ]
        when String.length b = 7
             && digits b && a <> ""
             && String.for_all
                  (fun c -> (c >= 'a' && c <= 'z') || c = '-' || c = '.')
                  (String.lowercase_ascii a) ->
          Some s
      | _ -> None)

let identify given =
  let s = String.trim given in
  let low = String.lowercase_ascii s in
  let doi_like =
    strip_prefix
      [
        "https://doi.org/";
        "http://doi.org/";
        "https://dx.doi.org/";
        "http://dx.doi.org/";
        "doi.org/";
        "doi:";
      ]
      low
  in
  if String.starts_with ~prefix:"10." doi_like && String.contains doi_like '/' then
    let arx = strip_prefix [ "10.48550/arxiv." ] doi_like in
    if arx <> doi_like then
      match arxiv_id arx with Some a -> Ok (Arxiv a) | None -> Ok (Doi doi_like)
    else Ok (Doi doi_like)
  else
    let a =
      strip_prefix
        [
          "https://arxiv.org/abs/";
          "http://arxiv.org/abs/";
          "https://arxiv.org/pdf/";
          "http://arxiv.org/pdf/";
          "arxiv.org/abs/";
          "arxiv.org/pdf/";
          "https://export.arxiv.org/abs/";
          "arxiv:";
        ]
        low
    in
    let a = if String.ends_with ~suffix:".pdf" a then String.sub a 0 (String.length a - 4) else a in
    match arxiv_id a with
    | Some a -> Ok (Arxiv a)
    | None ->
        Error
          (Printf.sprintf
             "%s is no DOI or arXiv id. lfm paper cite takes a DOI (10.1038/nature14539), an arXiv \
              id (1706.03762) or their doi.org or arxiv.org address."
             (Text.quote given))

(* ── Answers ── *)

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

let crossref_type = function
  | "journal-article" -> "article"
  | "proceedings-article" -> "inproceedings"
  | "book-chapter" | "book-section" | "book-part" | "reference-entry" -> "incollection"
  | "book" | "monograph" | "edited-book" | "reference-book" -> "book"
  | "report" | "report-component" -> "techreport"
  | "dissertation" -> "phdthesis"
  | _ -> "misc"

let retraction_types = [ "retraction"; "withdrawal"; "removal"; "partial_retraction" ]

let of_crossref body =
  match Json.of_string body with
  | Error e -> Error ("Crossref's answer is not JSON: " ^ e)
  | Ok j -> (
      match assoc "message" j with
      | Some (`Assoc _ as m) ->
          let title = clean (first_str "title" m) in
          let subtitle = clean (first_str "subtitle" m) in
          let title =
            if
              subtitle = ""
              || Text.contains (String.lowercase_ascii title) (String.lowercase_ascii subtitle)
            then title
            else title ^ ": " ^ subtitle
          in
          let person p : Lock.author option =
            match (str "family" p, str "name" p) with
            | "", "" -> None
            | "", name -> Some { family = clean name; given = "" }
            | family, _ -> Some { family = clean family; given = clean (str "given" p) }
          in
          let authors =
            match List.filter_map person (list "author" m) with
            | [] -> List.filter_map person (list "editor" m)
            | l -> l
          in
          let year =
            List.find_map
              (fun k ->
                match assoc k m with
                | Some d -> (
                    match assoc "date-parts" d with
                    | Some (`List (`List (y :: _) :: _)) -> int_of y
                    | _ -> None)
                | None -> None)
              [ "issued"; "published-print"; "published-online"; "published"; "created" ]
            |> Option.value ~default:0
          in
          let updates k =
            List.filter_map
              (fun u -> match str "type" u with "" -> None | t -> Some (String.lowercase_ascii t))
              (list k m)
          in
          let retracted =
            List.exists
              (fun t -> List.mem t retraction_types)
              (updates "updated-by" @ updates "update-to")
            || (match assoc "relation" m with
              | Some (`Assoc r) -> List.mem_assoc "is-retracted-by" r
              | _ -> false)
            || String.starts_with ~prefix:"retracted" (String.lowercase_ascii title)
          in
          let doi = String.lowercase_ascii (str "DOI" m) in
          if title = "" && doi = "" then Error "Crossref's answer names no work."
          else
            Ok
              {
                source = "crossref";
                doi;
                arxiv = "";
                title;
                authors;
                year;
                container = clean (first_str "container-title" m);
                typ = crossref_type (str "type" m);
                volume = str "volume" m;
                issue = str "issue" m;
                pages = str "page" m;
                publisher = clean (str "publisher" m);
                url = (if doi = "" then str "URL" m else "https://doi.org/" ^ doi);
                retracted;
              }
      | _ -> Error "Crossref's answer has no message.")

let openalex_type = function
  | "article" | "review" | "letter" | "editorial" -> "article"
  | "book" -> "book"
  | "book-chapter" -> "incollection"
  | "dissertation" -> "phdthesis"
  | "report" -> "techreport"
  | _ -> "misc"

let of_openalex body =
  match Json.of_string body with
  | Error e -> Error ("OpenAlex's answer is not JSON: " ^ e)
  | Ok (`Assoc _ as j) ->
      let title = clean (match str "title" j with "" -> str "display_name" j | t -> t) in
      let doi =
        String.lowercase_ascii
          (strip_prefix
             [ "https://doi.org/"; "http://doi.org/" ]
             (String.lowercase_ascii (str "doi" j)))
      in
      let authors =
        List.filter_map
          (fun a ->
            match assoc "author" a with
            | Some au -> ( match str "display_name" au with "" -> None | n -> Some (split_name n))
            | None -> None)
          (list "authorships" j)
      in
      let container =
        match assoc "primary_location" j with
        | Some l -> (
            match assoc "source" l with Some s -> clean (str "display_name" s) | None -> "")
        | None -> ""
      in
      if title = "" then Error "OpenAlex's answer names no work."
      else
        Ok
          {
            source = "openalex";
            doi;
            arxiv = "";
            title;
            authors;
            year = Option.value ~default:0 (Option.bind (assoc "publication_year" j) int_of);
            container;
            typ = openalex_type (str "type" j);
            volume = "";
            issue = "";
            pages = "";
            publisher = "";
            url = (if doi = "" then str "id" j else "https://doi.org/" ^ doi);
            retracted = (match assoc "is_retracted" j with Some (`Bool b) -> b | _ -> false);
          }
  | Ok _ -> Error "OpenAlex's answer is not a work."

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

let of_arxiv body =
  match tag body "entry" with
  | None -> Error "arXiv has no such paper."
  | Some (e, _) ->
      let get n = match tag e n with Some (t, _) -> clean t | None -> "" in
      let title = get "title" in
      let id =
        let raw = get "id" in
        match Text.find raw "/abs/" with
        | Some a -> unversioned (String.sub raw (a + 5) (String.length raw - a - 5))
        | None -> ""
      in
      if title = "" || id = "" || title = "Error" then Error "arXiv has no such paper."
      else
        let authors =
          List.map
            (fun a -> split_name (match tag a "name" with Some (n, _) -> n | None -> a))
            (tags e "author")
        in
        let published = get "published" in
        let year =
          if String.length published >= 4 then
            Option.value ~default:0 (int_of_string_opt (String.sub published 0 4))
          else 0
        in
        let comment = String.lowercase_ascii (get "arxiv:comment") in
        let doi = String.lowercase_ascii (get "arxiv:doi") in
        let primary =
          match Text.find e "<arxiv:primary_category" with
          | Some a -> (
              match Text.find ~from:a e "term=\"" with
              | Some t -> (
                  match String.index_from_opt e (t + 6) '"' with
                  | Some q -> String.sub e (t + 6) (q - t - 6)
                  | None -> "")
              | None -> "")
          | None -> ""
        in
        Ok
          {
            source = "arxiv";
            doi;
            arxiv = id;
            title;
            authors;
            year;
            container = get "arxiv:journal_ref";
            typ = "misc";
            volume = "";
            issue = primary;
            pages = "";
            publisher = "";
            url = "https://arxiv.org/abs/" ^ id;
            retracted = Text.contains comment "withdrawn" || Text.contains comment "retracted";
          }

(* ── The entry ── *)

let stopwords =
  [
    "a";
    "an";
    "the";
    "on";
    "of";
    "in";
    "for";
    "and";
    "to";
    "with";
    "from";
    "towards";
    "toward";
    "is";
    "are";
    "how";
    "what";
    "why";
    "do";
    "does";
    "at";
    "by";
    "retracted";
    "der";
    "die";
    "das";
    "le";
    "la";
    "les";
    "el";
    "un";
    "une";
    "ein";
    "eine";
  ]

let ascii s =
  String.concat ""
    (List.map (String.make 1)
       (List.filter
          (fun c -> (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9'))
          (List.init (String.length s) (String.get s))))

let key ~existing w =
  let family =
    match w.authors with
    | a :: _ -> ascii (String.concat "" (String.split_on_char ' ' (Refs.fold a.family)))
    | [] -> ""
  in
  let family = if family = "" then "anon" else family in
  let word =
    List.find_opt
      (fun x -> x <> "" && (not (List.mem x stopwords)) && not (digits x))
      (List.map ascii (String.split_on_char ' ' (Refs.fold w.title)))
    |> Option.value ~default:""
  in
  let base = family ^ (if w.year > 0 then string_of_int w.year else "nd") ^ word in
  let rec pick k =
    let c = if k = 0 then base else base ^ String.make 1 (Char.chr (Char.code 'a' + k)) in
    if List.mem c existing && k < 25 then pick (k + 1) else c
  in
  pick 0

(* A value for BibTeX: braces dropped, the characters LaTeX reads escaped. *)
let esc s =
  let b = Buffer.create (String.length s) in
  String.iter
    (function
      | '{' | '}' -> ()
      | ('&' | '%' | '$' | '#' | '_') as c ->
          Buffer.add_char b '\\';
          Buffer.add_char b c
      | '\\' -> ()
      | c -> Buffer.add_char b c)
    s;
  Buffer.contents b

let bibtex ~key w =
  let b = Buffer.create 512 in
  Printf.bprintf b "@%s{%s,\n" w.typ key;
  let f name v = if String.trim v <> "" then Printf.bprintf b "  %s = {%s},\n" name v in
  f "author"
    (String.concat " and "
       (List.map
          (fun (a : Lock.author) ->
            if a.given = "" then "{" ^ esc a.family ^ "}" else esc a.family ^ ", " ^ esc a.given)
          w.authors));
  f "title" (esc w.title);
  (match w.typ with
  | "article" -> f "journal" (esc w.container)
  | "inproceedings" | "incollection" -> f "booktitle" (esc w.container)
  | "phdthesis" -> f "school" (esc w.publisher)
  | "techreport" -> f "institution" (esc w.publisher)
  | _ -> if w.source <> "arxiv" then f "howpublished" (esc w.container));
  if w.source = "arxiv" && w.container <> "" then f "note" (esc w.container);
  f "year" (if w.year > 0 then string_of_int w.year else "");
  f "volume" (esc w.volume);
  if w.source <> "arxiv" then f "number" (esc w.issue);
  f "pages"
    (let p = esc w.pages in
     match String.index_opt p '-' with
     | Some k when not (Text.contains p "--") ->
         String.sub p 0 k ^ "--" ^ String.sub p (k + 1) (String.length p - k - 1)
     | _ -> p);
  if not (List.mem w.typ [ "phdthesis"; "techreport" ]) then f "publisher" (esc w.publisher);
  f "doi" w.doi;
  if w.arxiv <> "" then begin
    f "eprint" w.arxiv;
    f "archiveprefix" "arXiv";
    if w.source = "arxiv" then f "primaryclass" w.issue
  end;
  if w.doi = "" then f "url" w.url;
  Buffer.add_string b "}\n";
  Buffer.contents b

let record ~key ~fetched w : Lock.record =
  {
    key;
    source = w.source;
    doi = w.doi;
    arxiv = w.arxiv;
    title = w.title;
    authors = w.authors;
    year = w.year;
    container = w.container;
    typ = w.typ;
    retracted = w.retracted;
    fetched;
  }

(* ── Fetching ── *)

let encode s =
  let b = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      match c with
      | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '.' | '_' | '~' | '/' | ':' ->
          Buffer.add_char b c
      | c -> Printf.bprintf b "%%%02X" (Char.code c))
    s;
  Buffer.contents b

let http : fetch =
 fun url ->
  match
    Eio_main.run @@ fun env ->
    Lfm_net.Http.get
      {
        Lfm_net.Http.net = (Eio.Stdenv.net env :> [ `Generic ] Eio.Net.ty Eio.Resource.t);
        clock = Eio.Stdenv.clock env;
      }
      [ url ]
  with
  | [ { body = Ok b; status; _ } ] when status >= 200 && status < 300 -> Ok b
  | [ { status; body = Ok _; _ } ] -> Error (`Status status)
  | [ { body = Error e; status; _ } ] ->
      if status >= 400 then Error (`Status status) else Error (`Failed e)
  | _ -> Error (`Failed "no answer")
  | exception e -> Error (`Failed (Printexc.to_string e))

let crossref_url doi = "https://api.crossref.org/works/" ^ encode doi
let openalex_url doi = "https://api.openalex.org/works/doi:" ^ encode doi
let arxiv_url id = "https://export.arxiv.org/api/query?id_list=" ^ encode id

let fetch_work (fetch : fetch) id =
  match id with
  | Arxiv a -> (
      let url = arxiv_url a in
      match fetch url with
      | Error (`Failed e) -> Error (Offline e)
      | Error (`Status s) ->
          if s = 404 || s = 400 then Error (Not_found url)
          else Error (Offline (Printf.sprintf "arXiv answered HTTP %d" s))
      | Ok body -> ( match of_arxiv body with Ok w -> Ok w | Error _ -> Error (Not_found url)))
  | Doi d -> (
      let retracted_by_openalex () =
        match fetch (openalex_url d) with
        | Ok body -> ( match of_openalex body with Ok w -> w.retracted | Error _ -> false)
        | Error _ -> false
      in
      match fetch (crossref_url d) with
      | Ok body -> (
          match of_crossref body with
          | Ok w -> Ok (if w.retracted then w else { w with retracted = retracted_by_openalex () })
          | Error e -> Error (Broken e))
      | Error (`Failed e) -> Error (Offline e)
      | Error (`Status s) when s <> 404 ->
          Error (Offline (Printf.sprintf "Crossref answered HTTP %d" s))
      | Error (`Status _) -> (
          (* Not registered with Crossref (DataCite, mEDRA): OpenAlex knows most of them. *)
          match fetch (openalex_url d) with
          | Ok body -> ( match of_openalex body with Ok w -> Ok w | Error e -> Error (Broken e))
          | Error (`Status 404) -> Error (Not_found ("https://doi.org/" ^ d))
          | Error (`Status s) -> Error (Offline (Printf.sprintf "OpenAlex answered HTTP %d" s))
          | Error (`Failed e) -> Error (Offline e)))

let run ~fetch ~today ~dir given =
  match identify given with
  | Error e -> Error (Unknown e)
  | Ok id -> (
      let bib_path = Filename.concat dir "references.bib" in
      let lock_path = Filename.concat dir Lock.file in
      let bib_text = Option.value ~default:"" (Fs.read bib_path) in
      match Lock.parse (Option.value ~default:"" (Fs.read lock_path)) with
      | Error e -> Error (Broken (Printf.sprintf "%s cannot be read: %s." lock_path e))
      | Ok lock -> (
          match fetch_work fetch id with
          | Error e -> Error e
          | Ok w when w.retracted -> Error (Retracted w)
          | Ok w -> (
              let entries, _ = Refs.parse bib_text in
              let same e =
                (w.doi <> "" && Refs.doi e = w.doi) || (w.arxiv <> "" && Refs.arxiv e = w.arxiv)
              in
              let existing = List.find_opt same entries in
              let cite_key, added, bib_text =
                match existing with
                | Some e -> (e.key, false, bib_text)
                | None ->
                    let k = key ~existing:(List.map (fun (e : Refs.entry) -> e.key) entries) w in
                    let sep =
                      if bib_text = "" then ""
                      else if String.ends_with ~suffix:"\n\n" bib_text then ""
                      else if String.ends_with ~suffix:"\n" bib_text then "\n"
                      else "\n\n"
                    in
                    (k, true, bib_text ^ sep ^ bibtex ~key:k w)
              in
              let lock = Lock.add lock (record ~key:cite_key ~fetched:today w) in
              match
                Fs.mkdir_p dir;
                if added then Fs.write_atomic bib_path bib_text;
                Fs.write_atomic lock_path (Lock.to_string lock)
              with
              | () -> Ok { cite_key; added; bib = bib_path; lock = lock_path; work = w }
              | exception Sys_error e -> Error (Broken e)
              | exception Unix.Unix_error (e, _, p) ->
                  Error (Broken (p ^ ": " ^ Unix.error_message e)))))

(* ── Tests ── *)

let%fixture fixture name = Option.get (Fs.read (Filename.concat "testdata" name))

let%test "identifiers: DOIs, arXiv ids and their addresses; anything else says what lfm takes" =
  identify "10.1038/NATURE14539" = Ok (Doi "10.1038/nature14539")
  && identify " https://doi.org/10.1016/S0140-6736(97)11096-0 "
     = Ok (Doi "10.1016/s0140-6736(97)11096-0")
  && identify "doi:10.1000/x" = Ok (Doi "10.1000/x")
  && identify "1706.03762v7" = Ok (Arxiv "1706.03762")
  && identify "arXiv:1706.03762" = Ok (Arxiv "1706.03762")
  && identify "https://arxiv.org/pdf/1706.03762v2.pdf" = Ok (Arxiv "1706.03762")
  && identify "10.48550/arXiv.1706.03762" = Ok (Arxiv "1706.03762")
  && identify "hep-th/9901001" = Ok (Arxiv "hep-th/9901001")
  && Result.is_error (identify "Smith 2020")
  && Result.is_error (identify "")

let%test "a Crossref answer reads as a work and its BibTeX entry" =
  match of_crossref (fixture "crossref_lecun.json") with
  | Error _ -> false
  | Ok w -> (
      let k = key ~existing:[] w in
      let entry = bibtex ~key:k w in
      w.title = "Deep learning" && w.year = 2015 && w.typ = "article" && (not w.retracted)
      && List.map (fun (a : Lock.author) -> a.family) w.authors = [ "LeCun"; "Bengio"; "Hinton" ]
      && k = "lecun2015deep"
      && key ~existing:[ "lecun2015deep"; "lecun2015deepb" ] w = "lecun2015deepc"
      && Text.contains entry
           "@article{lecun2015deep,\n\
           \  author = {LeCun, Yann and Bengio, Yoshua and Hinton, Geoffrey},"
      && Text.contains entry "  journal = {Nature},\n"
      && Text.contains entry "  pages = {436--444},\n"
      &&
      (* The entry reads back as its record: the reference check's view. *)
      match Refs.parse entry with
      | [ e ], [] ->
          Refs.title e = w.title
          && Refs.year e = 2015
          && Refs.doi e = "10.1038/nature14539"
          && Refs.missing e = []
      | _ -> false)

let%test "retractions: Crossref's updated-by, the title, OpenAlex's is_retracted" =
  (match of_crossref (fixture "crossref_retracted.json") with
    | Ok w -> w.retracted && w.year = 1998
    | Error _ -> false)
  && (match of_openalex (fixture "openalex_retracted.json") with
    | Ok w -> w.retracted && w.year = 1998 && (List.hd w.authors).family = "Wakefield"
    | Error _ -> false)
  && Result.is_error (of_crossref "{}")
  && Result.is_error (of_crossref "not json")

let%test "an arXiv answer reads as a preprint; an empty feed is no paper" =
  (match of_arxiv (fixture "arxiv_attention.xml") with
    | Ok w -> (
        let entry = bibtex ~key:(key ~existing:[] w) w in
        w.arxiv = "1706.03762" && w.year = 2017
        && w.title = "Attention Is All You Need"
        && List.length w.authors = 8
        && (List.nth w.authors 5).family = "Gomez"
        && key ~existing:[] w = "vaswani2017attention"
        && Text.contains entry
             "  eprint = {1706.03762},\n  archiveprefix = {arXiv},\n  primaryclass = {cs.CL},\n"
        &&
        match Refs.parse entry with
        | [ e ], [] -> Refs.arxiv e = "1706.03762" && Refs.missing e = []
        | _ -> false)
    | Error _ -> false)
  && of_arxiv (fixture "arxiv_none.xml") = Error "arXiv has no such paper."

(* A registry that answers from the fixtures, by URL. *)
let%fixture stub ?(fail = false) () : fetch =
 fun url ->
  if fail then Error (`Failed "network unreachable")
  else if url = crossref_url "10.1038/nature14539" then Ok (fixture "crossref_lecun.json")
  else if url = crossref_url "10.1016/s0140-6736(97)11096-0" then
    Ok (fixture "crossref_retracted.json")
  else if url = arxiv_url "1706.03762" then Ok (fixture "arxiv_attention.xml")
  else if String.starts_with ~prefix:"https://export.arxiv.org/" url then
    Ok (fixture "arxiv_none.xml")
  else Error (`Status 404)

let%test
    "cite writes the entry and its record once; a second cite of the work returns its key [budget \
     100ms: temporary files]" =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ()) (Printf.sprintf "lfm-cite-%d" (Unix.getpid ()))
  in
  Fs.rm_rf dir;
  let today = "2026-12-13" in
  let first = run ~fetch:(stub ()) ~today ~dir "https://doi.org/10.1038/nature14539" in
  let second = run ~fetch:(stub ()) ~today ~dir "10.1038/nature14539" in
  let third = run ~fetch:(stub ()) ~today ~dir "1706.03762" in
  let bib = Option.value ~default:"" (Fs.read (Filename.concat dir "references.bib")) in
  let lock =
    Lock.parse (Option.value ~default:"" (Fs.read (Filename.concat dir "references.lock")))
  in
  let ok =
    (match (first, second, third) with
      | Ok a, Ok b, Ok c ->
          a.added && a.cite_key = "lecun2015deep" && (not b.added) && b.cite_key = a.cite_key
          && c.cite_key = "vaswani2017attention"
      | _ -> false)
    && List.map (fun (e : Refs.entry) -> e.key) (fst (Refs.parse bib))
       = [ "lecun2015deep"; "vaswani2017attention" ]
    && (match lock with
      | Ok rs ->
          List.map (fun (r : Lock.record) -> r.key) rs = [ "lecun2015deep"; "vaswani2017attention" ]
      | Error _ -> false)
    && (match run ~fetch:(stub ()) ~today ~dir "10.1016/S0140-6736(97)11096-0" with
      | Error (Retracted _) -> true
      | _ -> false)
    && (match run ~fetch:(stub ()) ~today ~dir "10.9999/nothing" with
      | Error (Not_found _) -> true
      | _ -> false)
    && (match run ~fetch:(stub ()) ~today ~dir "9999.99999" with
      | Error (Not_found _) -> true
      | _ -> false)
    && (match run ~fetch:(stub ~fail:true ()) ~today ~dir "10.1038/x" with
      | Error (Offline _) -> true
      | _ -> false)
    &&
    match run ~fetch:(stub ()) ~today ~dir "nonsense" with
    | Error (Unknown _) -> true
    | _ -> false
  in
  Fs.rm_rf dir;
  ok
