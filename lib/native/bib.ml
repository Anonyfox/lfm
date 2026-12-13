(* native/rust/src/bib.rs. *)
open Engine

type source = Bibtex | Csl_json
type name = { family : string; given : string }

type entry = {
  key : string;
  kind : string;
  title : string option;
  authors : name list;
  editors : name list;
  year : int option;
  container : string option;
  volume : string option;
  issue : string option;
  pages : string option;
  doi : string option;
  url : string option;
  arxiv : string option;
  publisher : string option;
  fields : (string * string) list;
  line : int;
  column : int;
}

type library = {
  source : source;
  text : string;
  entries : entry list;
  problems : Engine.problem list;
}

type style = Apa | Ieee | Vancouver | Chicago | Nature
type mode = Normal | Narrative | Suppress_author
type cite = { key : string; locator : string option; mode : mode }
type citation = { html : string; text : string }
type reference = { key : string; label : string; html : string }

type formatted = {
  locale : string;
  citations : citation list;
  bibliography : reference list;
  missing : string list;
}

let attribution =
  "Citation styles and locales: the Citation Style Language project, https://citationstyles.org/, \
   CC BY-SA 3.0 https://creativecommons.org/licenses/by-sa/3.0/"

let style_of_string = function
  | "apa" -> Some Apa
  | "ieee" -> Some Ieee
  | "vancouver" -> Some Vancouver
  | "chicago" -> Some Chicago
  | "nature" -> Some Nature
  | _ -> None

let style_name = function
  | Apa -> "apa"
  | Ieee -> "ieee"
  | Vancouver -> "vancouver"
  | Chicago -> "chicago"
  | Nature -> "nature"

let source_name = function Bibtex -> "bibtex" | Csl_json -> "csl-json"
let ostr k v = match opt k v with Some (`String s) -> Some s | _ -> None
let oint k v = match opt k v with Some (`Int i) -> Some i | _ -> None
let names k v = List.map (fun n -> { family = str "family" n; given = str "given" n }) (list k v)

let entry v : entry =
  {
    key = str "key" v;
    kind = str "type" v;
    title = ostr "title" v;
    authors = names "authors" v;
    editors = names "editors" v;
    year = oint "year" v;
    container = ostr "container" v;
    volume = ostr "volume" v;
    issue = ostr "issue" v;
    pages = ostr "pages" v;
    doi = ostr "doi" v;
    url = ostr "url" v;
    arxiv = ostr "arxiv" v;
    publisher = ostr "publisher" v;
    fields =
      List.map
        (function `List [ `String k; `String v ] -> (k, v) | _ -> malformed "a field")
        (list "fields" v);
    line = int "line" v;
    column = int "column" v;
  }

let request source text extra =
  let w = Frame.writer ~size:(String.length text) () in
  Frame.encode w
    (`Assoc ([ ("kind", `String (source_name source)); ("text_blob", Frame.blob w text) ] @ extra))

let read ?(file = "") source text =
  call "the reference reader (biblatex)" bib_parse (request source text []) (fun v _ ->
      ({
         source;
         text;
         entries = List.map entry (list "entries" v);
         problems =
           List.map
             (fun p ->
               { message = str "message" p; file; line = int "line" p; column = int "column" p })
             (list "problems" v);
       }
        : library))

let format ~style ~language (lib : library) groups =
  let cite (c : cite) =
    `Assoc
      ([
         ("key", `String c.key);
         ( "mode",
           `String
             (match c.mode with
             | Normal -> "normal"
             | Narrative -> "narrative"
             | Suppress_author -> "suppress-author") );
       ]
      @ match c.locator with Some l -> [ ("locator", `String l) ] | None -> [])
  in
  let extra =
    [
      ("style", `String (style_name style));
      ("locale", `String language);
      ("citations", `List (List.map (fun g -> `List (List.map cite g)) groups));
    ]
  in
  call "the citation formatter (hayagriva)" bib_format (request lib.source lib.text extra)
    (fun v _ ->
      let citations =
        List.map
          (fun c : citation -> { html = str "html" c; text = str "text" c })
          (list "citations" v)
      in
      if List.length citations <> List.length groups then malformed "another number of citations";
      ({
         locale = str "locale" v;
         citations;
         bibliography =
           List.map
             (fun r : reference ->
               { key = str "key" r; label = str "label" r; html = str "html" r })
             (list "bibliography" v);
         missing = List.map (function `String s -> s | _ -> malformed "a key") (list "missing" v);
       }
        : formatted))

(* ── Tests ── *)

let%fixture bib =
  {|@article{grady2019,
  author = {Grady, Jessica S. and Her, Malina and Moreno, Geena and Perez, Catherine and Yelinek, Jillian},
  title = {Emotions in storybooks: A comparison of storybooks that represent ethnic and racial groups in the {United States}},
  journal = {Psychology of Popular Media Culture},
  year = {2019}, volume = {8}, number = {3}, pages = {207--217},
  doi = {10.1037/ppm0000185}
}
@book{jackson2019,
  author = {Jackson, Lynne M.},
  title = {The psychology of prejudice: From attitudes to social action},
  edition = {2}, publisher = {American Psychological Association}, year = {2019},
  doi = {10.1037/0000168-000}
}
@inproceedings{vaswani2017,
  author = {Vaswani, Ashish and Shazeer, Noam and Parmar, Niki},
  title = {Attention is all you need},
  booktitle = {Advances in Neural Information Processing Systems 30},
  editor = {Guyon, Isabelle and von Luxburg, Ulrike},
  pages = {5998--6008}, year = {2017}, publisher = {Curran Associates}, address = {Red Hook, NY, USA}
}
@misc{devlin2018,
  author = {Devlin, Jacob and Chang, Ming-Wei and Lee, Kenton and Toutanova, Kristina},
  title = {{BERT}: Pre-training of deep bidirectional transformers for language understanding},
  year = {2018}, eprint = {1810.04805}, archivePrefix = {arXiv}
}
|}

let%fixture one key : cite list = [ { key; locator = None; mode = Normal } ]

let%test "BibTeX is read into entries with their fields and lines" =
  match read ~file:"references.bib" Bibtex bib with
  | Ok ({ entries = [ a; b; c; d ]; problems = []; _ } : library) ->
      a.key = "grady2019" && a.kind = "article-journal" && a.year = Some 2019
      && a.authors
         = [
             { family = "Grady"; given = "Jessica S." };
             { family = "Her"; given = "Malina" };
             { family = "Moreno"; given = "Geena" };
             { family = "Perez"; given = "Catherine" };
             { family = "Yelinek"; given = "Jillian" };
           ]
      && a.pages = Some "207-217" && a.issue = Some "3" && a.line = 1
      && b.doi = Some "10.1037/0000168-000"
      && b.line = 8 && c.kind = "paper-conference"
      && List.length c.editors = 2
      && d.kind = "article" && d.arxiv = Some "1810.04805"
      && List.mem ("eprint", "1810.04805") d.fields
  | _ -> false

let%test "APA and IEEE format a journal article, a book, a proceedings paper and a preprint" =
  match read Bibtex bib with
  | Error _ -> false
  | Ok lib -> (
      let groups = List.map one [ "grady2019"; "jackson2019"; "vaswani2017"; "devlin2018" ] in
      match
        (format ~style:Apa ~language:"en" lib groups, format ~style:Ieee ~language:"en" lib groups)
      with
      | Ok apa, Ok ieee ->
          List.map (fun (c : citation) -> c.text) apa.citations
          = [
              "(Grady et al., 2019)";
              "(Jackson, 2019)";
              "(Vaswani et al., 2017)";
              "(Devlin et al., 2018)";
            ]
          && List.map (fun (c : citation) -> c.text) ieee.citations = [ "[1]"; "[2]"; "[3]"; "[4]" ]
          && (match apa.bibliography with
            | r :: _ ->
                r.key = "devlin2018"
                && r.html
                   = "Devlin, J., Chang, M.-W., Lee, K., &amp; Toutanova, K. (2018). <i>BERT: \
                      Pre-training of deep bidirectional transformers for language \
                      understanding</i> (arXiv:1810.04805). arXiv. <a \
                      href=\"https://doi.org/10.48550/arXiv.1810.04805\">https://doi.org/10.48550/arXiv.1810.04805</a>"
            | [] -> false)
          && (match ieee.bibliography with
            | r :: _ ->
                r.label = "[1]"
                && r.html
                   = "J. S. Grady, M. Her, G. Moreno, C. Perez, and J. Yelinek, “Emotions in \
                      storybooks: A comparison of storybooks that represent ethnic and racial \
                      groups in the United States,” <i>Psychology of Popular Media Culture</i>, \
                      vol. 8, no. 3, pp. 207–217, 2019, doi: <a \
                      href=\"https://doi.org/10.1037/ppm0000185\">10.1037/ppm0000185</a>."
            | [] -> false)
          && apa.locale = "en-US" && apa.missing = []
      | _ -> false)

let%test "locators, narrative citations, unknown keys and the language's terms" =
  match read Bibtex bib with
  | Error _ -> false
  | Ok lib -> (
      let groups =
        [
          [ ({ key = "grady2019"; locator = Some "p. 4"; mode = Normal } : cite) ];
          [ ({ key = "jackson2019"; locator = None; mode = Narrative } : cite) ];
          one "nobody";
          one "vaswani2017";
        ]
      in
      match format ~style:Apa ~language:"de-AT" lib groups with
      | Ok f ->
          f.locale = "de-DE" && f.missing = [ "nobody" ]
          && List.map (fun (c : citation) -> c.text) f.citations
             = [ "(Grady et al., 2019, S. 4)"; "Jackson (2019)"; ""; "(Vaswani et al., 2017)" ]
          && List.length f.bibliography = 3
      | Error _ -> false)

let%test "CSL-JSON is read alike; problems are located in the file" =
  let json =
    {|[
  {"id": "a", "type": "book", "title": "T", "author": [{"literal": "World Health Organization"}], "issued": {"date-parts": [[2020, 5]]}},
  {"id": "b", "title": "no type"}
]|}
  in
  match
    ( read ~file:"references.json" Csl_json json,
      read ~file:"r.bib" Bibtex "@book{x,\n title = {Open\n" )
  with
  | Ok j, Ok b -> (
      (match j.entries with
        | [ e ] ->
            e.authors = [ { family = "World Health Organization"; given = "" } ]
            && e.year = Some 2020
        | _ -> false)
      && (match j.problems with [ p ] -> p.file = "references.json" && p.line = 3 | _ -> false)
      && b.entries = []
      && match b.problems with [ p ] -> p.file = "r.bib" && p.line >= 1 | _ -> false)
  | _ -> false
