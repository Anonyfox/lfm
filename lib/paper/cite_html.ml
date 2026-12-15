open Lfm_base
open Cite_fields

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
