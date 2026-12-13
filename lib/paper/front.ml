open Lfm_base
module P = Lfm_lang.Markdown.Paper

type author = {
  name : string;
  affiliation : string;
  orcid : string;
  email : string;
  corresponding : bool;
  organization : bool;
  line : int;
}

type t = {
  title : string;
  short_title : string;
  subtitle : string;
  authors : author list;
  date : string;
  version : string;
  keywords : string list;
  abstract : string;
  line : int;
  lines : (string * int) list;
}

let keys =
  [
    "title"; "short-title"; "subtitle"; "authors"; "date"; "version"; "keywords"; "abstract"; "lang";
  ]

let author_keys = [ "name"; "affiliation"; "orcid"; "email"; "corresponding"; "organization" ]

(* What stands in for an author nobody named: placeholder words, reserved and example addresses
   (RFC 2606, RFC 6761), ORCID's documented sample iD. *)
let placeholders =
  [
    "anonymous";
    "anon";
    "undisclosed";
    "unknown";
    "n/a";
    "na";
    "tbd";
    "tba";
    "todo";
    "none";
    "author";
    "author name";
    "your name";
    "name";
    "first last";
    "firstname lastname";
    "john doe";
    "jane doe";
    "max mustermann";
    "erika mustermann";
    "placeholder";
    "lorem ipsum";
    "xxx";
    "redacted";
    "withheld";
    "affiliation";
    "institution";
    "organisation";
    "organization";
    "company";
    "university";
    "your university";
    "your institution";
  ]

let placeholder_text v =
  let l = String.lowercase_ascii (String.trim v) in
  l <> ""
  && (List.mem l placeholders
     || List.exists
          (fun w -> Text.contains l w)
          [
            "undisclosed"; "placeholder"; "withheld"; "lorem ipsum"; "redacted"; "your name"; "tbd";
          ]
     || String.contains l '<' || String.contains l '[' || Text.contains l "xxx")

let reserved_email e =
  let l = String.lowercase_ascii (String.trim e) in
  match String.rindex_opt l '@' with
  | None -> false
  | Some k ->
      let local = String.sub l 0 k and domain = String.sub l (k + 1) (String.length l - k - 1) in
      let labels = String.split_on_char '.' domain in
      List.mem local
        [ "test"; "example"; "foo"; "user"; "name"; "noreply"; "no-reply"; "nobody"; "email" ]
      || List.mem "example" labels
      || List.exists
           (fun tld -> String.ends_with ~suffix:("." ^ tld) ("." ^ domain))
           [ "invalid"; "test"; "example"; "localhost"; "local" ]

let sample_orcid = "0000-0002-1825-0097"

let orcid_ok s =
  let s = String.trim s in
  let s =
    List.fold_left
      (fun s p ->
        if String.starts_with ~prefix:p s then
          String.sub s (String.length p) (String.length s - String.length p)
        else s)
      s
      [ "https://orcid.org/"; "http://orcid.org/"; "orcid.org/" ]
  in
  let digits = String.concat "" (String.split_on_char '-' s) in
  String.length s = 19
  && List.for_all (fun i -> s.[i] = '-') [ 4; 9; 14 ]
  && String.length digits = 16
  && String.for_all (fun c -> c >= '0' && c <= '9') (String.sub digits 0 15)
  &&
  let total = ref 0 in
  String.iteri (fun i c -> if i < 15 then total := (!total + Char.code c - 48) * 2) digits;
  let r = (12 - (!total mod 11)) mod 11 in
  let check = if r = 10 then 'X' else Char.chr (48 + r) in
  Char.uppercase_ascii digits.[15] = check

let read (paper : P.t) =
  let out = ref [] in
  let add line message fix = out := (line, message, fix) :: !out in
  let fs = paper.front in
  let last = List.fold_left (fun a (f : P.field) -> max a f.line) 1 fs in
  List.iter
    (fun (f : P.field) ->
      if not (List.mem f.key keys) then
        add f.line
          (Printf.sprintf "Front matter key %s is none a paper has." (Text.quote f.key))
          ("Use " ^ String.concat ", " keys ^ "."))
    fs;
  let scalar key =
    match P.field key fs with
    | Some { value = P.Scalar s; _ } -> String.trim s
    | Some { value = P.Items _; line; _ } ->
        add line
          (Printf.sprintf "%s is a list; it takes one value." key)
          (Printf.sprintf "Write %s: <value>." key);
        ""
    | None -> ""
  in
  let title = scalar "title" in
  if title = "" then
    add last "The paper has no title." "Write title: <the paper's title> in the front matter.";
  let authors =
    match P.field "authors" fs with
    | None -> []
    | Some { value = P.Scalar s; line; _ } ->
        (* authors: Ann Smith, Bo Ng: names alone. *)
        if String.trim s = "" then []
        else
          List.map
            (fun n ->
              {
                name = String.trim n;
                affiliation = "";
                orcid = "";
                email = "";
                corresponding = false;
                organization = false;
                line;
              })
            (List.filter (fun n -> String.trim n <> "") (String.split_on_char ',' s))
    | Some { value = P.Items items; _ } ->
        List.filter_map
          (function
            | P.Plain (name, line) ->
                Some
                  {
                    name;
                    affiliation = "";
                    orcid = "";
                    email = "";
                    corresponding = false;
                    organization = false;
                    line;
                  }
            | P.Fields (fields, line) ->
                let get k =
                  match P.field k fields with Some f -> String.trim (P.text f.value) | None -> ""
                in
                List.iter
                  (fun (f : P.field) ->
                    if not (List.mem f.key author_keys) then
                      add f.line
                        (Printf.sprintf "Author key %s is none lfm knows." (Text.quote f.key))
                        ("Use " ^ String.concat ", " author_keys ^ "."))
                  fields;
                let name = get "name" in
                if name = "" then
                  add line "An author has no name." "Give every author name: <their full name>.";
                let orcid = get "orcid" in
                if orcid <> "" && not (orcid_ok orcid) then
                  add
                    (match P.field "orcid" fields with Some f -> f.line | None -> line)
                    (Printf.sprintf "ORCID %s is not a valid iD." (Text.quote orcid))
                    "Copy the iD from the author's ORCID record: four groups of four digits, the \
                     last checked.";
                let email = get "email" in
                if email <> "" && not (String.contains email '@') then
                  add
                    (match P.field "email" fields with Some f -> f.line | None -> line)
                    (Printf.sprintf "Email %s has no @." (Text.quote email))
                    "Write the author's address in full.";
                let corresponding =
                  match String.lowercase_ascii (get "corresponding") with
                  | "true" | "yes" -> true
                  | "" | "false" | "no" -> false
                  | v ->
                      add
                        (match P.field "corresponding" fields with
                        | Some f -> f.line
                        | None -> line)
                        (Printf.sprintf "corresponding is %s; it is true or false." (Text.quote v))
                        "Write corresponding: true for the author readers write to.";
                      false
                in
                let at k = match P.field k fields with Some f -> f.line | None -> line in
                let organization =
                  match String.lowercase_ascii (get "organization") with
                  | "true" | "yes" -> true
                  | "" | "false" | "no" -> false
                  | v ->
                      add (at "organization")
                        (Printf.sprintf "organization is %s; it is true or false." (Text.quote v))
                        "Write organization: true when the author is an organisation, not a person.";
                      false
                in
                List.iter
                  (fun k ->
                    let v = get k in
                    if placeholder_text v then
                      add (at k)
                        (Printf.sprintf "Author %s %s is a placeholder, not a %s." k (Text.quote v)
                           (if k = "name" then "name" else "value"))
                        "Ask the owner who the authors are; without an answer, the seller's \
                         organisation (lfm.json seller.name) is the author, with organization: \
                         true. Leave out what nobody gave.")
                  [ "name"; "affiliation" ];
                if email <> "" && reserved_email email then
                  add (at "email")
                    (Printf.sprintf "Email %s is a reserved or example address, not the author's."
                       (Text.quote email))
                    "Give the address readers really reach the author at, or leave email out.";
                if orcid = sample_orcid then
                  add (at "orcid")
                    "ORCID 0000-0002-1825-0097 is ORCID's sample iD, not the author's."
                    "Copy the author's own iD from their ORCID record, or leave orcid out.";
                if name = "" then None
                else
                  Some
                    {
                      name;
                      affiliation = get "affiliation";
                      orcid;
                      email;
                      corresponding;
                      organization;
                      line;
                    })
          items
  in
  let keywords =
    match P.field "keywords" fs with
    | Some { value = P.Items items; _ } ->
        List.filter_map
          (function P.Plain (k, _) -> Some (String.trim k) | P.Fields _ -> None)
          items
    | Some { value = P.Scalar s; _ } ->
        String.split_on_char (if String.contains s ';' then ';' else ',') s
        |> List.map String.trim
        |> List.filter (( <> ) "")
    | None -> []
  in
  ( {
      title;
      short_title = scalar "short-title";
      subtitle = scalar "subtitle";
      authors;
      date = scalar "date";
      version = scalar "version";
      keywords;
      abstract = scalar "abstract";
      line = last;
      lines = List.map (fun (f : P.field) -> (f.key, f.line)) fs;
    },
    List.stable_sort (fun (a, _, _) (b, _, _) -> compare a b) (List.rev !out) )

let words s = List.length (Text.words s)

(* The paper's leading section of this name: its paragraphs' text and its heading's line. *)
let leading (paper : P.t) names =
  let rec go = function
    | { P.kind = P.Heading { text; _ }; line } :: rest
      when List.mem (String.lowercase_ascii (String.trim (P.plain text))) names ->
        let rec body acc = function
          | { P.kind = P.Para t; _ } :: rest -> body (P.plain t :: acc) rest
          | _ -> String.concat "\n\n" (List.rev acc)
        in
        Some (body [] rest, line)
    | { P.kind = P.Heading _; _ } :: _ -> None
    | _ :: rest -> go rest
    | [] -> None
  in
  go paper.blocks

let summary_names kind =
  (if kind = Some Plan.Whitepaper then
     [ "executive summary"; "summary"; "management summary"; "synthèse"; "resumen ejecutivo" ]
   else [])
  @ [ "abstract"; "zusammenfassung"; "kurzfassung"; "résumé"; "resumen" ]

let abstract ~kind paper (t : t) =
  if t.abstract <> "" then
    Some (t.abstract, match List.assoc_opt "abstract" t.lines with Some l -> l | None -> t.line)
  else leading paper (summary_names kind)

let check ~kind paper (t : t) =
  let out = ref [] in
  let add line message fix = out := (line, message, fix) :: !out in
  let whitepaper = kind = Some Plan.Whitepaper in
  (match abstract ~kind paper t with
  | None ->
      add t.line
        (if whitepaper then "The whitepaper has no executive summary."
         else "The paper has no abstract.")
        (if whitepaper then
           "Lead with ## Executive summary: the problem, the approach, the evidence and the \
            recommendation in at most 300 words."
         else
           "Write abstract: in the front matter, or lead with ## Abstract: background, methods, \
            results and conclusion in 150 to 250 words.")
  | Some (text, line) ->
      let w = words text in
      if whitepaper then
        begin if w > 300 then
          add line
            (Printf.sprintf "The executive summary has %d words; it holds at most 300." w)
            "Keep the problem, the recommendation and the evidence for it; move the rest into the \
             paper."
        end
      else if w < 150 || w > 250 then
        add line
          (Printf.sprintf "The abstract has %d words; it holds 150 to 250." w)
          "State background, methods, results with their numbers, and the conclusion, each in a \
           sentence or two.");
  let k = List.length t.keywords in
  if k < 3 || k > 8 then
    add
      (match List.assoc_opt "keywords" t.lines with Some l -> l | None -> t.line)
      (Printf.sprintf "The paper has %d keywords; it needs 3 to 8." k)
      "List the terms a reader would search for, as keywords: [a, b, c].";
  if t.authors = [] then
    add t.line "The paper names no author."
      "List the authors under authors:, each with their name; ask the owner who they are, and \
       without an answer name the seller's organisation (lfm.json seller.name) with organization: \
       true."
  else begin
    let emails = List.exists (fun a -> a.email <> "") t.authors in
    let marked = List.filter (fun a -> a.corresponding) t.authors in
    if (emails || List.length t.authors > 1) && marked = [] then
      add (List.hd t.authors).line
        (if emails then "An author has an email, but none is marked corresponding."
         else "The paper has several authors, but none is marked corresponding.")
        "Mark the author readers write to with corresponding: true and give their email.";
    List.iter
      (fun a ->
        if a.email = "" then
          add a.line
            (Printf.sprintf "%s is the corresponding author but has no email." (Text.quote a.name))
            "Give the address readers write to, or leave corresponding out.")
      marked
  end;
  List.stable_sort (fun (a, _, _) (b, _, _) -> compare a b) (List.rev !out)

let%fixture paper_src =
  {|---
title: "Sleep and Exams"
short-title: Sleep
authors:
  - name: Ann Smith
    affiliation: University of Somewhere
    orcid: 0000-0003-4210-971X
    email: ann.smith@uni-somewhere.edu
    corresponding: true
  - name: Bo Ng
    affiliation: Institute
keywords: [sleep, exams, students]
abstract: >
  Students sleep.
  They score.
---

# Introduction
|}

let%test "the front matter reads its authors, keywords and abstract with lines" =
  let paper = P.read ~lang:"en" paper_src in
  let t, problems = read paper in
  problems = [] && paper.problems = [] && t.title = "Sleep and Exams" && t.short_title = "Sleep"
  && List.map (fun a -> (a.name, a.line, a.corresponding)) t.authors
     = [ ("Ann Smith", 5, true); ("Bo Ng", 10, false) ]
  && (List.hd t.authors).orcid = "0000-0003-4210-971X"
  && t.keywords = [ "sleep"; "exams"; "students" ]
  && t.abstract = "Students sleep. They score."
  && check ~kind:(Some Plan.Empirical) paper t
     = [
         ( 13,
           "The abstract has 4 words; it holds 150 to 250.",
           "State background, methods, results with their numbers, and the conclusion, each in a \
            sentence or two." );
       ]

let%test "wrong keys, a bad ORCID, an author without a name are found at their lines" =
  let paper =
    P.read ~lang:"en"
      "---\n\
       title: T\n\
       colour: red\n\
       authors:\n\
      \  - name: A\n\
      \    orcid: 0000-0002-1825-0098\n\
      \    wobble: 1\n\
      \  - affiliation: X\n\
       ---\n"
  in
  let _, problems = read paper in
  List.map (fun (l, m, _) -> (l, m)) problems
  = [
      (3, "Front matter key \"colour\" is none a paper has.");
      (6, "ORCID \"0000-0002-1825-0098\" is not a valid iD.");
      (7, "Author key \"wobble\" is none lfm knows.");
      (8, "An author has no name.");
    ]

let%test "a leading Abstract section counts; a whitepaper's executive summary may be longer" =
  let long = String.concat " " (List.init 200 (fun _ -> "word")) in
  let paper kind_heading =
    P.read ~lang:"en"
      ("---\n\
        title: T\n\
        keywords: a, b, c\n\
        authors:\n\
       \  - name: A\n\
       \    affiliation: X\n\
       \    email: a@x.org\n\
       \    corresponding: true\n\
        ---\n\n\
        ## " ^ kind_heading ^ "\n\n" ^ long ^ "\n\n# Introduction\n")
  in
  let p = paper "Abstract" in
  let t, _ = read p in
  let w = paper "Executive summary" in
  let tw, _ = read w in
  check ~kind:(Some Plan.Empirical) p t = []
  && check ~kind:(Some Plan.Whitepaper) w tw = []
  && orcid_ok "https://orcid.org/0000-0002-1694-233X"

let%fixture authors_problems block =
  let paper = P.read ~lang:"en" ("---\ntitle: T\nauthors:\n" ^ block ^ "---\n") in
  let t, problems = read paper in
  ( List.map (fun (_, m, _) -> m) problems,
    List.filter_map
      (fun (_, m, _) ->
        if Text.contains m "author" || Text.contains m "corresponding" then Some m else None)
      (check ~kind:(Some Plan.Empirical) paper t) )

let%test
    "authors: one person or organisation is enough; placeholders and reserved addresses are source \
     errors; several authors or an email need a corresponding author" =
  authors_problems "  - name: Riverside Systems Lab\n    organization: true\n" = ([], [])
  && authors_problems "  - name: Ann Smith\n" = ([], [])
  && authors_problems "  - name: Anonymous\n    affiliation: Affiliation undisclosed\n"
     = ( [
           "Author name \"Anonymous\" is a placeholder, not a name.";
           "Author affiliation \"Affiliation undisclosed\" is a placeholder, not a value.";
         ],
         [] )
  && fst
       (authors_problems
          "  - name: Ann Smith\n    email: ann@example.invalid\n    corresponding: true\n")
     = [ "Email \"ann@example.invalid\" is a reserved or example address, not the author's." ]
  && snd (authors_problems "  - name: Ann Smith\n    email: ann@uni.edu\n")
     = [ "An author has an email, but none is marked corresponding." ]
  && snd (authors_problems "  - name: Ann Smith\n  - name: Bo Ng\n")
     = [ "The paper has several authors, but none is marked corresponding." ]
  && snd (authors_problems "  - name: Ann Smith\n    corresponding: true\n  - name: Bo Ng\n")
     = [ "\"Ann Smith\" is the corresponding author but has no email." ]
  && authors_problems
       "  - name: Ann Smith\n    email: ann@uni.edu\n    corresponding: true\n  - Bo Ng\n"
     = ([], [])
  && List.mem "The paper names no author."
       (List.map
          (fun (_, m, _) -> m)
          (check ~kind:None
             (P.read ~lang:"en" "---\ntitle: T\n---\n")
             (fst (read (P.read ~lang:"en" "---\ntitle: T\n---\n")))))
