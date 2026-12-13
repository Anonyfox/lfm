open Lfm_base

type id = Doi of string | Arxiv of string | Isbn of string | Url of string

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
  isbn : string;
  sha256 : string;
  supplied : string list;
}

type error =
  | Unknown of string
  | Not_found of string
  | Offline of string
  | Broken of string
  | Retracted of work
  | Incomplete of string * string list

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

(* An ISBN-10 or ISBN-13 with its check digit right, hyphens and spaces allowed, as ISBN-13. *)
let isbn given =
  let s = String.trim given in
  let low = String.lowercase_ascii s in
  let s = strip_prefix [ "isbn:"; "isbn-13:"; "isbn-10:"; "isbn "; "isbn" ] low in
  let d =
    String.concat ""
      (List.map (String.make 1)
         (List.filter (fun c -> c <> '-' && c <> ' ') (List.init (String.length s) (String.get s))))
  in
  let value c = Char.code c - 48 in
  let thirteen d =
    String.length d = 13
    && digits d
    &&
    let sum = ref 0 in
    String.iteri (fun i c -> sum := !sum + (value c * if i mod 2 = 0 then 1 else 3)) d;
    !sum mod 10 = 0
  in
  if thirteen d && (String.starts_with ~prefix:"978" d || String.starts_with ~prefix:"979" d) then
    Some d
  else if
    String.length d = 10
    && digits (String.sub d 0 9)
    && (digits (String.sub d 9 1) || d.[9] = 'x')
    &&
    let sum = ref 0 in
    String.iteri (fun i c -> sum := !sum + ((10 - i) * if c = 'x' then 10 else value c)) d;
    !sum mod 11 = 0
  then (
    let body = "978" ^ String.sub d 0 9 in
    let sum = ref 0 in
    String.iteri (fun i c -> sum := !sum + (value c * if i mod 2 = 0 then 1 else 3)) body;
    Some (body ^ string_of_int ((10 - (!sum mod 10)) mod 10)))
  else None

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
    | None -> (
        match isbn s with
        | Some i -> Ok (Isbn i)
        | None ->
            if
              (String.starts_with ~prefix:"https://" low || String.starts_with ~prefix:"http://" low)
              && String.length s > 10
              && not (String.contains s ' ')
            then Ok (Url s)
            else
              Error
                (Printf.sprintf
                   "%s is no DOI, arXiv id, ISBN or web address. lfm paper cite takes a DOI \
                    (10.1038/nature14539), an arXiv id (1706.03762), an ISBN (978-0-262-03384-8) \
                    or the http(s) address of a report, standard or web page."
                   (Text.quote given)))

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
                isbn = "";
                sha256 = "";
                supplied = [];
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
            isbn = "";
            sha256 = "";
            supplied = [];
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
            isbn = "";
            sha256 = "";
            supplied = [];
          }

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

(* An attribute list's values by lowercase name: name="v", name='v', name=v. *)
let attributes s =
  let n = String.length s in
  let out = ref [] in
  let i = ref 0 in
  let is_name c =
    (c >= 'a' && c <= 'z')
    || (c >= 'A' && c <= 'Z')
    || (c >= '0' && c <= '9')
    || c = '-' || c = ':' || c = '_' || c = '.'
  in
  while !i < n do
    if is_name s.[!i] then (
      let a = !i in
      while !i < n && is_name s.[!i] do
        incr i
      done;
      let name = String.lowercase_ascii (String.sub s a (!i - a)) in
      while !i < n && s.[!i] = ' ' do
        incr i
      done;
      if !i < n && s.[!i] = '=' then (
        incr i;
        while !i < n && s.[!i] = ' ' do
          incr i
        done;
        if !i < n && (s.[!i] = '"' || s.[!i] = '\'') then (
          let q = s.[!i] in
          let a = !i + 1 in
          let e = Option.value ~default:n (String.index_from_opt s a q) in
          out := (name, entities (String.sub s a (e - a))) :: !out;
          i := e + 1)
        else
          let a = !i in
          while !i < n && s.[!i] <> ' ' && s.[!i] <> '>' do
            incr i
          done;
          out := (name, entities (String.sub s a (!i - a))) :: !out))
    else incr i
  done;
  List.rev !out

(* Every element of [name] (lowercase) in [html]: its attributes. *)
let elements html name =
  let low = String.lowercase_ascii html in
  let rec go from acc =
    match Text.find ~from low ("<" ^ name) with
    | None -> List.rev acc
    | Some a -> (
        let after = a + String.length name + 1 in
        if
          after < String.length low
          && not (List.mem low.[after] [ ' '; '\n'; '\t'; '\r'; '/'; '>' ])
        then go after acc
        else
          match String.index_from_opt html after '>' with
          | None -> List.rev acc
          | Some e -> go (e + 1) ((attributes (String.sub html after (e - after)), e + 1) :: acc))
  in
  go 0 []

let organisation name : Lock.author = { family = clean name; given = "" }

(* JSON-LD's object: the first with a headline or a name that is no site or organisation. *)
let json_ld html =
  let low = String.lowercase_ascii html in
  let rec scripts from acc =
    match Text.find ~from low "application/ld+json" with
    | None -> List.rev acc
    | Some a -> (
        match String.index_from_opt html a '>' with
        | None -> List.rev acc
        | Some gt -> (
            match Text.find ~from:gt low "</script" with
            | None -> List.rev acc
            | Some e -> scripts e (String.sub html (gt + 1) (e - gt - 1) :: acc)))
  in
  let rec objects (j : Json.t) =
    match j with
    | `List l -> List.concat_map objects l
    | `Assoc _ -> j :: (match assoc "@graph" j with Some g -> objects g | None -> [])
    | _ -> []
  in
  let candidates =
    List.concat_map
      (fun s -> match Json.of_string s with Ok j -> objects j | Error _ -> [])
      (scripts 0 [])
  in
  List.find_opt
    (fun o ->
      let t = String.lowercase_ascii (str "@type" o) in
      (not (List.mem t [ "website"; "organization"; "breadcrumblist"; "person"; "webpage" ]))
      && (str "headline" o <> "" || str "name" o <> ""))
    candidates
  |> function
  | Some o -> Some o
  | None -> List.find_opt (fun o -> str "datePublished" o <> "") candidates

(* The text a reader sees, folded: tags, scripts and styles dropped. *)
let visible html =
  let low = String.lowercase_ascii html in
  let b = Buffer.create (String.length html / 2) in
  let n = String.length html in
  let i = ref 0 in
  while !i < n do
    if html.[!i] = '<' then
      let skip_to close =
        match Text.find ~from:!i low close with
        | Some e -> i := e + String.length close
        | None -> i := n
      in
      if Text.at low !i "<script" then skip_to "</script>"
      else if Text.at low !i "<style" then skip_to "</style>"
      else (
        (match String.index_from_opt html !i '>' with Some e -> i := e + 1 | None -> i := n);
        Buffer.add_char b ' ')
    else (
      Buffer.add_char b html.[!i];
      incr i)
  done;
  Refs.fold (entities (Buffer.contents b))

let host url =
  let s = strip_prefix [ "https://"; "http://" ] url in
  let s = match String.index_opt s '/' with Some k -> String.sub s 0 k | None -> s in
  strip_prefix [ "www." ] (String.lowercase_ascii s)

(* The publication date a page shows as <time datetime>: the one inside its <article> or <main>,
   else the page's only one (several that differ are a list of other things' dates). *)
let time_date html =
  let low = String.lowercase_ascii html in
  let dated from stop =
    List.filter_map
      (fun (attrs, at) ->
        if at < from || at > stop then None
        else
          match List.assoc_opt "datetime" attrs with
          | Some d when year_in d > 0 -> Some (String.trim d)
          | _ -> None)
      (elements html "time")
  in
  let region tag =
    match Text.find low ("<" ^ tag) with
    | Some a -> (
        match Text.find ~from:a low ("</" ^ tag ^ ">") with Some e -> Some (a, e) | None -> None)
    | None -> None
  in
  match
    List.find_map
      (fun tag ->
        match region tag with
        | Some (a, e) -> ( match dated a e with d :: _ -> Some d | [] -> None)
        | None -> None)
      [ "article"; "main" ]
  with
  | Some d -> d
  | None -> (
      match List.sort_uniq compare (List.map year_in (dated 0 max_int)) with
      | [ _ ] -> ( match dated 0 max_int with d :: _ -> d | [] -> "")
      | _ -> "")

let of_html html =
  let metas = List.map fst (elements html "meta") in
  let by key =
    List.filter_map
      (fun attrs ->
        let k =
          match
            List.find_map (fun a -> List.assoc_opt a attrs) [ "name"; "property"; "itemprop" ]
          with
          | Some k -> String.lowercase_ascii k
          | None -> ""
        in
        match List.assoc_opt "content" attrs with
        | Some c when k = key && String.trim c <> "" -> Some (clean c)
        | _ -> None)
      metas
  in
  let first keys = List.find_map (fun k -> match by k with v :: _ -> Some v | [] -> None) keys in
  let ld = json_ld html in
  let ld_str k = match ld with Some o -> clean (str k o) | None -> "" in
  let ld_name k =
    match ld with
    | Some o -> (
        match assoc k o with
        | Some (`String s) -> [ (clean s, false) ]
        | Some (`Assoc _ as a) ->
            [ (clean (str "name" a), String.lowercase_ascii (str "@type" a) = "organization") ]
        | Some (`List l) ->
            List.filter_map
              (function
                | `String s -> Some (clean s, false)
                | `Assoc _ as a ->
                    Some
                      (clean (str "name" a), String.lowercase_ascii (str "@type" a) = "organization")
                | _ -> None)
              l
        | _ -> [])
    | None -> []
  in
  let site = first [ "og:site_name"; "citation_publisher"; "dc.publisher"; "dcterms.publisher" ] in
  let page_title =
    match tag html "title" with
    | Some (t, _) -> (
        let t = clean t in
        (* "Report | Site": the site's name is no part of the work's title. *)
        match site with
        | Some sn ->
            List.fold_left
              (fun t sep ->
                match Text.find t (sep ^ sn) with
                | Some k -> String.trim (String.sub t 0 k)
                | None -> t)
              t
              [ " | "; " – "; " - "; " — "; " · " ]
        | None -> t)
    | None -> ""
  in
  let title =
    match first [ "citation_title"; "dc.title"; "dcterms.title"; "og:title" ] with
    | Some t -> t
    | None -> (
        match ld_str "headline" with
        | "" -> ( match ld_str "name" with "" -> page_title | n -> n)
        | h -> h)
  in
  let date =
    match
      first
        [
          "citation_publication_date";
          "citation_date";
          "citation_online_date";
          "dc.date.issued";
          "dcterms.issued";
          "dc.date";
          "dcterms.date";
          "article:published_time";
          "datepublished";
          "citation_year";
        ]
    with
    | Some d -> d
    | None -> (
        match ld_str "datePublished" with
        | "" -> ( match ld_str "dateCreated" with "" -> time_date html | d -> d)
        | d -> d)
  in
  let persons = by "citation_author" @ by "dc.creator" @ by "dcterms.creator" in
  let authors =
    match persons with
    | _ :: _ ->
        List.map
          (fun n ->
            if String.contains n ',' then
              match String.index_opt n ',' with
              | Some k ->
                  ({
                     family = String.trim (String.sub n 0 k);
                     given = String.trim (String.sub n (k + 1) (String.length n - k - 1));
                   }
                    : Lock.author)
              | None -> split_name n
            else split_name n)
          persons
    | [] -> (
        match List.filter (fun (n, _) -> n <> "") (ld_name "author") with
        | _ :: _ as l -> List.map (fun (n, org) -> if org then organisation n else split_name n) l
        | [] -> (
            (* A comma lists a team or several names: whose is the work is not stated. *)
            match by "author" with
            | a :: _ when not (String.contains a ',') -> [ split_name a ]
            | _ -> []))
  in
  let publisher =
    match
      first
        [
          "citation_technical_report_institution";
          "citation_publisher";
          "dc.publisher";
          "dcterms.publisher";
          "publisher";
        ]
    with
    | Some p -> p
    | None -> (
        match ld_name "publisher" with
        | (n, _) :: _ when n <> "" -> n
        | _ -> Option.value ~default:"" site)
  in
  {
    m_title = title;
    m_year = year_in date;
    m_authors = authors;
    m_publisher = publisher;
    m_report =
      (by "citation_technical_report_institution" <> []
      || by "citation_pdf_url" <> []
      ||
      match ld with
      | Some o -> List.mem (String.lowercase_ascii (str "@type" o)) [ "report"; "techarticle" ]
      | None -> false);
    m_text = visible html;
  }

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

(* A PDF's objects as the metadata needs them: an object's dictionary or stream by its number,
   in the file or inside an object stream, its stream inflated when deflated. *)
type pdf_file = { raw : string; streams : (int * string) list  (** Object streams' objects. *) }

let is_digit c = c >= '0' && c <= '9'

(* The number before " 0 R" after [key] in [text]: "/Metadata 12 0 R". *)
let reference text key =
  let n = String.length text in
  let rec go from =
    match Text.find ~from text key with
    | None -> None
    | Some k ->
        let i = ref (k + String.length key) in
        if
          !i < n
          && ((text.[!i] >= 'a' && text.[!i] <= 'z') || (text.[!i] >= 'A' && text.[!i] <= 'Z'))
        then go !i
        else (
          while !i < n && (text.[!i] = ' ' || text.[!i] = '\n' || text.[!i] = '\r') do
            incr i
          done;
          let a = !i in
          while !i < n && is_digit text.[!i] do
            incr i
          done;
          let num = String.sub text a (!i - a) in
          let rest = String.sub text !i (min 8 (n - !i)) in
          let rest =
            String.concat ""
              (String.split_on_char '\r' (String.concat " " (String.split_on_char '\n' rest)))
          in
          if num <> "" && String.starts_with ~prefix:" 0 R" rest then int_of_string_opt num
          else go !i)
  in
  go 0

(* The stream data after a dictionary at [at]: from "stream" to "endstream", inflated. *)
let stream_data pdf dict_start =
  let n = String.length pdf in
  match Text.find ~from:dict_start pdf "stream" with
  | None -> None
  | Some k ->
      let dict = String.sub pdf dict_start (k - dict_start) in
      let d = k + 6 in
      let d = if d < n && pdf.[d] = '\r' then d + 1 else d in
      let d = if d < n && pdf.[d] = '\n' then d + 1 else d in
      let stop = match Text.find ~from:d pdf "endstream" with Some e -> e | None -> n in
      let data = String.sub pdf d (stop - d) in
      if Text.contains dict "FlateDecode" then
        if String.length data > 2 then
          Result.to_option
            (Zip.inflate ~limit:(8 * 1024 * 1024) (String.sub data 2 (String.length data - 2)))
        else None
      else Some data

(* Where "N 0 obj" starts in the file, a digit not before it. *)
let object_at pdf num =
  let key = string_of_int num ^ " 0 obj" in
  let rec go from =
    match Text.find ~from pdf key with
    | None -> None
    | Some k when k > 0 && is_digit pdf.[k - 1] -> go (k + 1)
    | Some k -> Some (k + String.length key)
  in
  go 0

let pdf_file pdf =
  (* Each object stream's objects, by number: "/N count /First offset", then pairs of numbers. *)
  let rec go from acc count =
    if count > 200 then acc
    else
      match Text.find ~from pdf "/ObjStm" with
      | None -> acc
      | Some k -> (
          let start =
            match Text.find ~from:(max 0 (k - 300)) pdf "<<" with Some d when d < k -> d | _ -> k
          in
          let dict = String.sub pdf start (min 300 (String.length pdf - start)) in
          let num key =
            match Text.find dict key with
            | Some i ->
                let j = ref (i + String.length key) in
                while !j < String.length dict && dict.[!j] = ' ' do
                  incr j
                done;
                let a = !j in
                while !j < String.length dict && is_digit dict.[!j] do
                  incr j
                done;
                int_of_string_opt (String.sub dict a (!j - a))
            | None -> None
          in
          match (stream_data pdf start, num "/N", num "/First") with
          | Some data, Some count_n, Some first when first <= String.length data ->
              let header =
                String.split_on_char ' '
                  (String.trim
                     (String.map
                        (fun c -> if c = '\n' || c = '\r' then ' ' else c)
                        (String.sub data 0 first)))
              in
              let ints = List.filter_map int_of_string_opt (List.filter (( <> ) "") header) in
              let rec pairs = function a :: b :: r -> (a, b) :: pairs r | _ -> [] in
              let ps = List.filteri (fun i _ -> i < count_n) (pairs ints) in
              let objs =
                List.mapi
                  (fun i (o, off) ->
                    let stop =
                      match List.nth_opt ps (i + 1) with
                      | Some (_, o2) -> first + o2
                      | None -> String.length data
                    in
                    let a = first + off in
                    ( o,
                      if a <= stop && stop <= String.length data then String.sub data a (stop - a)
                      else "" ))
                  ps
              in
              go (k + 7) (objs @ acc) (count + 1)
          | _ -> go (k + 7) acc (count + 1))
  in
  { raw = pdf; streams = go 0 [] 0 }

(* An object's dictionary text, and its stream when it has one. *)
let pdf_object f num =
  match object_at f.raw num with
  | Some at ->
      let stop =
        match Text.find ~from:at f.raw "endobj" with Some e -> e | None -> String.length f.raw
      in
      let text = String.sub f.raw at (stop - at) in
      let data = if Text.contains text "stream" then stream_data f.raw at else None in
      Some (text, data)
  | None -> Option.map (fun t -> (t, None)) (List.assoc_opt num f.streams)

(* The document's own metadata: the catalog's /Metadata stream and the trailer's /Info, never
   the XMP of an image placed in it. *)
let pdf_metadata pdf =
  let f = pdf_file pdf in
  let catalog =
    let in_objects = List.find_opt (fun (_, t) -> Text.contains t "/Catalog") f.streams in
    match in_objects with
    | Some (_, t) -> Some t
    | None -> (
        match Text.find pdf "/Catalog" with
        | Some k ->
            let a =
              match Text.find ~from:(max 0 (k - 2000)) pdf "obj" with
              | Some o when o < k -> o
              | _ -> max 0 (k - 400)
            in
            let e =
              match Text.find ~from:k pdf "endobj" with Some e -> e | None -> String.length pdf
            in
            (* The nearest "obj" before it: search backwards. *)
            let rec back i =
              if i < 3 then a else if String.sub pdf (i - 3) 3 = "obj" then i else back (i - 1)
            in
            let a = back k in
            Some (String.sub pdf a (e - a))
        | None -> None)
  in
  let xmp =
    match Option.bind catalog (fun c -> reference c "/Metadata") with
    | Some n -> ( match pdf_object f n with Some (_, Some data) -> data | _ -> "")
    | None -> ""
  in
  let info =
    (* The trailer's /Info, or the cross-reference stream's: the last one in the file. *)
    let rec last from acc =
      match Text.find ~from pdf "/Info" with Some k -> last (k + 5) (Some k) | None -> acc
    in
    match last 0 None with
    | Some k -> (
        match reference (String.sub pdf k (min 40 (String.length pdf - k))) "/Info" with
        | Some n -> ( match pdf_object f n with Some (t, _) -> t | None -> "")
        | None -> "")
    | None -> ""
  in
  (xmp, info)

(* An XMP element's text: <dc:title><rdf:Alt><rdf:li …>Text</rdf:li>… or <xmp:CreateDate>2023…. *)
let xmp body name =
  match tag body name with
  | None -> []
  | Some (inner, _) -> (
      match tags inner "rdf:li" with [] -> [ clean inner ] | lis -> List.map clean lis)

let of_pdf pdf =
  let xmp_text, info = pdf_metadata pdf in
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

type supply = {
  as_title : string option;
  as_year : int option;
  as_authors : string list;
  as_publisher : string option;
}

let nothing = { as_title = None; as_year = None; as_authors = []; as_publisher = None }

(* "Schor, Juliet" a person; a name without a comma an organisation, whole. *)
let supplied_author a : Lock.author =
  match String.index_opt a ',' with
  | Some k ->
      {
        family = String.trim (String.sub a 0 k);
        given = String.trim (String.sub a (k + 1) (String.length a - k - 1));
      }
  | None -> organisation a

let of_document ~url ~(supply : supply) bytes =
  let pdf = String.length bytes >= 5 && String.sub bytes 0 5 = "%PDF-" in
  let m = if pdf then of_pdf bytes else of_html bytes in
  let confirmed v =
    let f = Refs.fold v in
    f <> "" && Text.contains m.m_text f
  in
  let supplied = ref [] in
  (* A value given on the command line wins; it counts as verified only where the document states
     it too. *)
  let pick field doc given same conf =
    match given with
    | Some g ->
        if not (same doc g || conf g) then supplied := field :: !supplied;
        Some g
    | None -> doc
  in
  let title =
    pick "title"
      (if m.m_title = "" then None else Some m.m_title)
      supply.as_title
      (fun d g -> match d with Some d -> Refs.fold d = Refs.fold g | None -> false)
      confirmed
  in
  let year =
    pick "year"
      (if m.m_year = 0 then None else Some m.m_year)
      supply.as_year
      (fun d g -> d = Some g)
      (fun _ -> false)
  in
  let authors =
    match supply.as_authors with
    | [] -> m.m_authors
    | given ->
        let as_authors = List.map supplied_author given in
        let doc = List.map (fun (a : Lock.author) -> Refs.fold a.family) m.m_authors in
        if
          not
            (List.for_all
               (fun (a : Lock.author) -> List.mem (Refs.fold a.family) doc || confirmed a.family)
               as_authors)
        then supplied := "author" :: !supplied;
        as_authors
  in
  let publisher =
    match
      pick "publisher"
        (if m.m_publisher = "" then None else Some m.m_publisher)
        supply.as_publisher
        (fun d g -> match d with Some d -> Refs.fold d = Refs.fold g | None -> false)
        confirmed
    with
    | Some p -> p
    | None -> host url
  in
  let missing =
    (if title = None then [ "title" ] else []) @ if year = None then [ "year" ] else []
  in
  if missing <> [] then Error missing
  else
    let report = m.m_report in
    (* Without a named author, the organisation that published it is its author, as APA and
       the other styles cite grey literature. *)
    let authors = if authors = [] then [ organisation publisher ] else authors in
    Ok
      {
        source = "web";
        doi = "";
        arxiv = "";
        title = Option.get title;
        authors;
        year = Option.get year;
        container = "";
        typ = (if report then "report" else "online");
        volume = "";
        issue = "";
        pages = "";
        publisher;
        url;
        retracted = false;
        isbn = "";
        sha256 = Digestif.SHA256.(to_hex (digest_string bytes));
        supplied = List.sort_uniq compare !supplied;
      }

(* ── Books by ISBN: Open Library ── *)

let openlibrary_url isbn = "https://openlibrary.org/isbn/" ^ isbn ^ ".json"
let openlibrary_author key = "https://openlibrary.org" ^ key ^ ".json"

let of_openlibrary ~isbn ~names body =
  match Json.of_string body with
  | Error e -> Error ("Open Library's answer is not JSON: " ^ e)
  | Ok (`Assoc _ as j) ->
      let title = clean (str "title" j) and subtitle = clean (str "subtitle" j) in
      if title = "" then Error "Open Library's answer names no book."
      else
        Ok
          {
            source = "openlibrary";
            doi = "";
            arxiv = "";
            title = (if subtitle = "" then title else title ^ ": " ^ subtitle);
            authors = List.map split_name names;
            year = year_in (str "publish_date" j);
            container = "";
            typ = "book";
            volume = "";
            issue = "";
            pages = "";
            publisher = clean (first_str "publishers" j);
            url = "";
            retracted = false;
            isbn;
            sha256 = "";
            supplied = [];
          }
  | Ok _ -> Error "Open Library's answer is not a book."

let author_keys body =
  match Json.of_string body with
  | Ok j ->
      List.filter_map
        (fun a -> match str "key" a with "" -> None | k -> Some k)
        (list "authors" j)
  | Error _ -> []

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
  let family =
    if family <> "" then family
    else
      match
        List.find_opt
          (fun x -> x <> "" && not (List.mem x stopwords))
          (List.map ascii (String.split_on_char ' ' (Refs.fold w.publisher)))
      with
      | Some p -> p
      | None -> "anon"
  in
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

let bibtex ?urldate ~key w =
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
  | "report" -> f "institution" (esc w.publisher)
  | "online" -> f "organization" (esc w.publisher)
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
  if not (List.mem w.typ [ "phdthesis"; "techreport"; "report"; "online" ]) then
    f "publisher" (esc w.publisher);
  f "isbn" w.isbn;
  f "doi" w.doi;
  if w.arxiv <> "" then begin
    f "eprint" w.arxiv;
    f "archiveprefix" "arXiv";
    if w.source = "arxiv" then f "primaryclass" w.issue
  end;
  if w.doi = "" then f "url" w.url;
  Option.iter (f "urldate") urldate;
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
    typ = (if w.typ = "online" then "webpage" else w.typ);
    retracted = w.retracted;
    fetched;
    url = (if w.source = "web" then w.url else "");
    isbn = w.isbn;
    sha256 = w.sha256;
    supplied = w.supplied;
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

let fetch_work ?(supply = nothing) (fetch : fetch) id =
  match id with
  | Url u -> (
      match fetch u with
      | Error (`Failed e) -> Error (Offline e)
      | Error (`Status (404 | 410)) -> Error (Not_found u)
      | Error (`Status s) -> Error (Offline (Printf.sprintf "%s answered HTTP %d" (host u) s))
      | Ok bytes -> (
          match of_document ~url:u ~supply bytes with
          | Ok w -> Ok w
          | Error missing -> Error (Incomplete (u, missing))))
  | Isbn i -> (
      let url = openlibrary_url i in
      match fetch url with
      | Error (`Failed e) -> Error (Offline e)
      | Error (`Status 404) -> Error (Not_found url)
      | Error (`Status s) -> Error (Offline (Printf.sprintf "Open Library answered HTTP %d" s))
      | Ok body ->
          let names =
            List.filter_map
              (fun k ->
                match fetch (openlibrary_author k) with
                | Ok a -> (
                    match Json.of_string a with
                    | Ok j -> ( match clean (str "name" j) with "" -> None | n -> Some n)
                    | Error _ -> None)
                | Error _ -> None)
              (author_keys body)
          in
          Result.map_error (fun e -> Broken e) (of_openlibrary ~isbn:i ~names body))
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

let run ?supply ?(locked = fun f -> f ()) ~fetch ~today ~dir given =
  match identify given with
  | Error e -> Error (Unknown e)
  | Ok id -> (
      let bib_path = Filename.concat dir "references.bib" in
      let lock_path = Filename.concat dir Lock.file in
      (* The network first; then the files are read, merged and written under the lock, so runs
         at once each add their work. *)
      match fetch_work ?supply fetch id with
      | Error e -> Error e
      | Ok w when w.retracted -> Error (Retracted w)
      | Ok w ->
          locked (fun () ->
              let bib_text = Option.value ~default:"" (Fs.read bib_path) in
              match Lock.parse (Option.value ~default:"" (Fs.read lock_path)) with
              | Error e -> Error (Broken (Printf.sprintf "%s cannot be read: %s." lock_path e))
              | Ok lock -> (
                  let entries, _ = Refs.parse bib_text in
                  let same e =
                    (w.doi <> "" && Refs.doi e = w.doi)
                    || (w.arxiv <> "" && Refs.arxiv e = w.arxiv)
                    || (w.isbn <> "" && Refs.isbn e = w.isbn)
                    || (w.source = "web" && Refs.url e = w.url)
                  in
                  let existing = List.find_opt same entries in
                  let cite_key, added, bib_text =
                    match existing with
                    | Some e -> (e.key, false, bib_text)
                    | None ->
                        let k =
                          key ~existing:(List.map (fun (e : Refs.entry) -> e.key) entries) w
                        in
                        let sep =
                          if bib_text = "" then ""
                          else if String.ends_with ~suffix:"\n\n" bib_text then ""
                          else if String.ends_with ~suffix:"\n" bib_text then "\n"
                          else "\n\n"
                        in
                        let urldate = if w.source = "web" then Some today else None in
                        (k, true, bib_text ^ sep ^ bibtex ?urldate ~key:k w)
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

let%test "an ISBN is read with its check digit, as ISBN-13; any other web address is a document" =
  identify "978-0-262-03384-8" = Ok (Isbn "9780262033848")
  && identify "ISBN 0-262-03384-4" = Ok (Isbn "9780262033848")
  && Result.is_error (identify "978-0-262-03384-9")
  && identify "https://autonomy.work/portfolio/uk4dwpilotresults/"
     = Ok (Url "https://autonomy.work/portfolio/uk4dwpilotresults/")
  && identify "https://doi.org/10.1038/nature14539" = Ok (Doi "10.1038/nature14539")

let%test "a report page's metadata: Open Graph, JSON-LD, the site's name off the title" =
  match
    of_document ~url:"https://www.4dayweek.com/germany" ~supply:nothing (fixture "web_report.html")
  with
  | Ok w -> (
      let entry = bibtex ~urldate:"2026-12-13" ~key:(key ~existing:[] w) w in
      w.title = "Four-Day Week Pilot Results in Germany"
      && w.year = 2024 && w.typ = "report" && w.supplied = []
      && w.authors = [ { family = "4 Day Week Global"; given = "" } ]
      && w.publisher = "4 Day Week Global"
      && String.length w.sha256 = 64
      && Text.contains entry "@report{"
      && Text.contains entry "  institution = {4 Day Week Global},\n"
      && Text.contains entry
           "  url = {https://www.4dayweek.com/germany},\n  urldate = {2026-12-13},\n"
      &&
      match Refs.parse entry with
      | [ e ], [] -> Refs.missing e = [] && Refs.url e = w.url
      | _ -> false)
  | Error _ -> false

let%test "a PDF report: XMP in a deflated stream over a file name in the Info dictionary" =
  match
    of_document ~url:"https://autonomy.work/r.pdf" ~supply:nothing (fixture "web_report.pdf")
  with
  | Ok w ->
      w.title = "The Results Are In: The UK's Four-Day Week Pilot"
      && w.year = 2023 && w.typ = "report"
      && w.publisher = "Autonomy Research Ltd"
      && List.map (fun (a : Lock.author) -> a.family) w.authors = [ "Autonomy" ]
  | Error _ -> false

let%test
    "a document without title or year names what to pass; given values it does not state are \
     recorded as supplied" =
  let bare = fixture "web_bare.pdf" and page = fixture "web_page_nodate.html" in
  of_document ~url:"https://x.org/a.pdf" ~supply:nothing bare = Error [ "title"; "year" ]
  && of_document ~url:"https://ec.europa.eu/wtd" ~supply:nothing page = Error [ "year" ]
  && (match
        of_document ~url:"https://x.org/a.pdf"
          ~supply:{ nothing with as_title = Some "Pilot report"; as_year = Some 2023 }
          bare
      with
    | Ok w -> w.supplied = [ "title"; "year" ] && w.title = "Pilot report"
    | Error _ -> false)
  &&
  match
    of_document ~url:"https://ec.europa.eu/wtd"
      ~supply:
        {
          nothing with
          as_year = Some 2003;
          as_publisher = Some "European Commission";
          as_authors = [ "European Commission" ];
        }
      page
  with
  | Ok w ->
      (* The page names its publisher in its text: that is confirmed; the year is not. *)
      w.supplied = [ "year" ] && w.typ = "online" && w.publisher = "European Commission"
  | Error _ -> false

let%test
    "an ISBN cites a book from Open Library; a fetched report is cited, locked with its address \
     and digest, and passes the reference check [budget 100ms: temporary files]" =
  let fetch url =
    if url = openlibrary_url "9780262033848" then Ok (fixture "openlibrary_edition.json")
    else if url = openlibrary_author "/authors/OL1A" then Ok (fixture "openlibrary_author1.json")
    else if url = openlibrary_author "/authors/OL2A" then Ok (fixture "openlibrary_author2.json")
    else if url = "https://autonomy.work/r.pdf" then Ok (fixture "web_report.pdf")
    else if url = "https://x.org/a.pdf" then Ok (fixture "web_bare.pdf")
    else Error (`Status 404)
  in
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "lfm-cite-web-%d" (Unix.getpid ()))
  in
  Fs.rm_rf dir;
  let today = "2026-12-13" in
  let book = run ~fetch ~today ~dir "isbn:9780262033848" in
  let report = run ~fetch ~today ~dir "https://autonomy.work/r.pdf" in
  let bare = run ~fetch ~today ~dir "https://x.org/a.pdf" in
  let bib = Option.value ~default:"" (Fs.read (Filename.concat dir "references.bib")) in
  let lock =
    Lock.parse (Option.value ~default:"" (Fs.read (Filename.concat dir "references.lock")))
  in
  let ok =
    match (book, report, bare, lock) with
    | Ok b, Ok r, Error (Incomplete (_, [ "title"; "year" ])), Ok records ->
        b.cite_key = "cormen2009introduction"
        && r.cite_key = "autonomy2023results"
        && Text.contains bib "  isbn = {9780262033848},\n"
        && Text.contains bib "  publisher = {MIT Press},\n"
        && List.exists
             (fun (x : Lock.record) ->
               x.url = "https://autonomy.work/r.pdf"
               && String.length x.sha256 = 64
               && x.typ = "report")
             records
        &&
        let paper =
          Lfm_lang.Markdown.Paper.read ~lang:"en"
            "---\n\
             title: T\n\
             ---\n\n\
             As reported [@autonomy2023results] and [@cormen2009introduction].\n"
        in
        Refs.check ~paper ~paper_file:"paper.md"
          ~bib:(fst (Refs.parse bib))
          ~bib_file:"references.bib" ~lock:records
        = []
    | _ -> false
  in
  Fs.rm_rf dir;
  ok

let%test
    "a PDF's own metadata only: the catalog's XMP, not a placed image's; Info in an object stream; \
     PDFDocEncoding" =
  (match
     of_document ~url:"https://autonomy.work/uk.pdf" ~supply:nothing
       (fixture "web_placed_image.pdf")
   with
    | Error [ "title" ] -> true
    | _ -> false)
  &&
  match
    of_document ~url:"https://autonomy.work/iceland.pdf" ~supply:nothing (fixture "web_objstm.pdf")
  with
  | Ok w ->
      w.title = "Going Public: Iceland\u{2019}s Journey to a Shorter Working Week"
      && w.year = 2021
      && List.map (fun (a : Lock.author) -> a.family) w.authors = [ "Haraldsson"; "Kellam" ]
  | Error _ -> false

let%test
    "a page's date from <time datetime> in its article or main, and its publisher meta; a list of \
     names in meta author is no author" =
  (match
     of_document ~url:"https://www.uni-muenster.de/news/view.php?cmdid=14338" ~supply:nothing
       (fixture "web_muenster.html")
   with
    | Ok w ->
        w.year = 2024
        && w.title = "Wellbeing increases when working hours are reduced"
        && w.publisher = "Universität Münster"
        && w.authors = [ { family = "Universität Münster"; given = "" } ]
    | Error _ -> false)
  &&
  match
    of_document ~url:"https://portugal.gov.pt/en/news" ~supply:nothing (fixture "web_portugal.html")
  with
  | Ok w ->
      w.year = 2023 && w.title = "95% of companies assess the four-day week experiment as positive"
  | Error _ -> false

let%test
    "a cite reads and merges the files inside its lock, after fetching: another cite that wrote \
     meanwhile is kept [budget 100ms: temporary files]" =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "lfm-cite-locked-%d" (Unix.getpid ()))
  in
  Fs.rm_rf dir;
  let today = "2026-12-13" in
  (* While the first run waits for its lock, a second one cites another work and writes. *)
  let meanwhile f =
    ignore (run ~fetch:(stub ()) ~today ~dir "1706.03762");
    f ()
  in
  let first = run ~locked:meanwhile ~fetch:(stub ()) ~today ~dir "10.1038/nature14539" in
  let bib = Option.value ~default:"" (Fs.read (Filename.concat dir "references.bib")) in
  let lock =
    Lock.parse (Option.value ~default:"" (Fs.read (Filename.concat dir "references.lock")))
  in
  Fs.rm_rf dir;
  Result.is_ok first
  && List.map (fun (e : Refs.entry) -> e.key) (fst (Refs.parse bib))
     = [ "vaswani2017attention"; "lecun2015deep" ]
  && match lock with Ok rs -> List.length rs = 2 | Error _ -> false
