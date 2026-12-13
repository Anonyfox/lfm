module P = Lfm_lang.Markdown.Paper
module B = Lfm_native.Bib

type words = {
  fig : string * string;
  table : string * string;
  eq : string * string;
  section : string * string;
  appendix : string * string;
  and_ : string;
  figure : string;
  figure_short : string;
  table_label : string;
  abstract : string;
  summary : string;
  keywords : string;
  references : string;
  appendix_title : string;
  corresponding : string;
  version : string;
  download_pdf : string;
  download_html : string;
  download_bib : string;
  pages_word : string;
}

let english =
  {
    fig = ("Fig.", "Figs.");
    table = ("Table", "Tables");
    eq = ("Eq.", "Eqs.");
    section = ("Section", "Sections");
    appendix = ("Appendix", "Appendices");
    and_ = "and";
    figure = "Figure";
    figure_short = "Fig.";
    table_label = "Table";
    abstract = "Abstract";
    summary = "Executive summary";
    keywords = "Keywords";
    references = "References";
    appendix_title = "Appendix";
    corresponding = "Corresponding author";
    version = "Version";
    download_pdf = "The paper as PDF, to read and print";
    download_html = "The paper as a web page, with linked citations";
    download_bib = "Its references as BibTeX, for a reference manager";
    pages_word = "pages";
  }

let german =
  {
    fig = ("Abb.", "Abb.");
    table = ("Tab.", "Tab.");
    eq = ("Gl.", "Gl.");
    section = ("Abschnitt", "Abschnitte");
    appendix = ("Anhang", "Anhänge");
    and_ = "und";
    figure = "Abbildung";
    figure_short = "Abb.";
    table_label = "Tabelle";
    abstract = "Zusammenfassung";
    summary = "Management Summary";
    keywords = "Schlüsselwörter";
    references = "Literatur";
    appendix_title = "Anhang";
    corresponding = "Korrespondenz";
    version = "Version";
    download_pdf = "Der Artikel als PDF, zum Lesen und Drucken";
    download_html = "Der Artikel als Webseite, mit verlinkten Zitaten";
    download_bib = "Die Literatur als BibTeX, für die Literaturverwaltung";
    pages_word = "Seiten";
  }

let french =
  {
    fig = ("Fig.", "Fig.");
    table = ("Tableau", "Tableaux");
    eq = ("Éq.", "Éq.");
    section = ("Section", "Sections");
    appendix = ("Annexe", "Annexes");
    and_ = "et";
    figure = "Figure";
    figure_short = "Fig.";
    table_label = "Tableau";
    abstract = "Résumé";
    summary = "Synthèse";
    keywords = "Mots-clés";
    references = "Références";
    appendix_title = "Annexe";
    corresponding = "Auteur correspondant";
    version = "Version";
    download_pdf = "L’article en PDF, à lire et à imprimer";
    download_html = "L’article en page web, avec les citations liées";
    download_bib = "Ses références en BibTeX, pour un gestionnaire de références";
    pages_word = "pages";
  }

let spanish =
  {
    fig = ("Fig.", "Figs.");
    table = ("Tabla", "Tablas");
    eq = ("Ec.", "Ecs.");
    section = ("Sección", "Secciones");
    appendix = ("Apéndice", "Apéndices");
    and_ = "y";
    figure = "Figura";
    figure_short = "Fig.";
    table_label = "Tabla";
    abstract = "Resumen";
    summary = "Resumen ejecutivo";
    keywords = "Palabras clave";
    references = "Referencias";
    appendix_title = "Apéndice";
    corresponding = "Autor de correspondencia";
    version = "Versión";
    download_pdf = "El artículo en PDF, para leer e imprimir";
    download_html = "El artículo como página web, con las citas enlazadas";
    download_bib = "Sus referencias en BibTeX, para un gestor de referencias";
    pages_word = "páginas";
  }

let words lang =
  match Lfm_base.Lang_tag.primary lang with
  | "de" -> german
  | "fr" -> french
  | "es" -> spanish
  | _ -> english

type t = {
  sections : (int * string) list;
  labels : (string * (P.ref_kind * string * int)) list;
  duplicates : (string * int) list;
  unlabelled : (int * string) list;
  first_callout : (string * int) list;
  notes : (string * int) list;
  appendix : int option;
  abstract_section : int option;
}

(* The inlines a block holds itself; lists and quotations hold blocks, walked on their own. *)
let own (b : P.block) =
  match b.kind with
  | Heading { text; _ } | Para text | Footnote { text; _ } -> [ text ]
  | Figure { caption; _ } | Chart { caption; _ } -> [ caption ]
  | Table { table; caption; _ } -> (caption :: table.head) @ List.concat table.rows
  | Equation _ | Listing _ | List _ | Quote _ -> []

let rec iter_inline f l =
  List.iter
    (fun x ->
      f x;
      match x with
      | P.Emph l | P.Strong l -> iter_inline f l
      | P.Link { text; _ } -> iter_inline f text
      | _ -> ())
    l

let letter n =
  if n <= 26 then String.make 1 (Char.chr (64 + n))
  else
    String.make 1 (Char.chr (64 + ((n - 1) / 26)))
    ^ String.make 1 (Char.chr (65 + ((n - 1) mod 26)))

let make ?(summary = false) (paper : P.t) =
  (* The leading Abstract or Executive summary section: the title block takes it, and the body
     never repeats it. *)
  let abstract_section =
    let names = Front.summary_names (if summary then Some Plan.Whitepaper else None) in
    let rec go = function
      | { P.kind = P.Heading { text; _ }; line } :: _
        when List.mem (String.lowercase_ascii (String.trim (P.plain text))) names ->
          Some line
      | { P.kind = P.Heading _; _ } :: _ -> None
      | _ :: rest -> go rest
      | [] -> None
    in
    go paper.blocks
  in
  (* ── Sections ── *)
  let sections = ref [] and labels = ref [] and duplicates = ref [] in
  let define id kind number line =
    if List.mem_assoc id !labels then duplicates := (id, line) :: !duplicates
    else labels := (id, (kind, number, line)) :: !labels
  in
  let appendix = ref None in
  let c = [| 0; 0; 0 |] in
  let top = ref 0 in
  List.iter
    (fun (b : P.block) ->
      match b.kind with
      | Heading { level; id; numbered; _ } ->
          let number =
            if id = Some "appendix" then (
              appendix := Some b.line;
              c.(0) <- 0;
              c.(1) <- 0;
              c.(2) <- 0;
              "")
            else if Some b.line = abstract_section || not numbered then ""
              (* Front matter before the first section (highlights, a plain-language summary)
                 is never numbered: no section 0. *)
            else if !appendix = None && level > 1 && c.(0) = 0 then ""
            else
              let rel =
                match !appendix with
                | None -> level
                | Some _ ->
                    if !top = 0 then top := level;
                    max 1 (level - !top + 1)
              in
              let rel = min 3 rel in
              c.(rel - 1) <- c.(rel - 1) + 1;
              for k = rel to 2 do
                c.(k) <- 0
              done;
              let parts = List.init rel (fun k -> c.(k)) in
              match (!appendix, parts) with
              | Some _, first :: rest ->
                  String.concat "." (letter first :: List.map string_of_int rest)
              | _ -> String.concat "." (List.map string_of_int parts)
          in
          sections := (b.line, number) :: !sections;
          Option.iter (fun id -> if id <> "appendix" then define id P.Sec number b.line) id
      | _ -> ())
    paper.blocks;
  (* ── Figures, tables, equations: by first callout, then by appearance ── *)
  let defined = Hashtbl.create 16 in
  P.walk
    (fun (b : P.block) ->
      match b.kind with
      | Figure { id = Some id; _ } | Chart { id = Some id; _ } ->
          Hashtbl.replace defined id (P.Fig, b.line)
      | Table { id = Some id; _ } -> Hashtbl.replace defined id (P.Tbl, b.line)
      | Equation { id = Some id; _ } -> Hashtbl.replace defined id (P.Eq, b.line)
      | _ -> ())
    paper.blocks;
  let counter = Hashtbl.create 4 in
  let next kind =
    let n = 1 + Option.value ~default:0 (Hashtbl.find_opt counter kind) in
    Hashtbl.replace counter kind n;
    string_of_int n
  in
  let numbered = Hashtbl.create 16 in
  let assign id =
    match Hashtbl.find_opt defined id with
    | Some (kind, _) when not (Hashtbl.mem numbered id) -> Hashtbl.replace numbered id (next kind)
    | _ -> ()
  in
  let first_callout = ref [] in
  let notes = ref [] in
  let unlabelled = ref [] in
  let seen_defs = Hashtbl.create 16 in
  P.walk
    (fun (b : P.block) ->
      List.iter
        (iter_inline (function
          | P.Ref { refs; line } ->
              List.iter
                (fun (_, id) ->
                  if not (List.mem_assoc id !first_callout) then
                    first_callout := (id, line) :: !first_callout;
                  assign id)
                refs
          | P.Note { label; _ } ->
              if not (List.mem_assoc label !notes) then
                notes := (label, List.length !notes + 1) :: !notes
          | _ -> ()))
        (own b);
      let place kind id =
        match id with
        | Some id ->
            if Hashtbl.mem seen_defs id then duplicates := (id, b.line) :: !duplicates
            else (
              Hashtbl.replace seen_defs id ();
              assign id;
              define id kind (Option.value ~default:"" (Hashtbl.find_opt numbered id)) b.line)
        | None -> if kind <> P.Eq then unlabelled := (b.line, next kind) :: !unlabelled
      in
      match b.kind with
      | Figure { id; _ } | Chart { id; _ } -> place P.Fig id
      | Table { id; _ } -> place P.Tbl id
      | Equation { id = Some _ as id; _ } -> place P.Eq id
      | _ -> ())
    paper.blocks;
  {
    sections = List.rev !sections;
    labels = List.rev !labels;
    duplicates = List.rev !duplicates;
    unlabelled = List.rev !unlabelled;
    first_callout = List.rev !first_callout;
    notes = List.rev !notes;
    appendix = !appendix;
    abstract_section;
  }

let number t id =
  match List.assoc_opt id t.labels with Some (_, n, _) when n <> "" -> Some n | _ -> None

let block_number t line =
  match List.find_opt (fun (_, (_, _, l)) -> l = line) t.labels with
  | Some (_, (_, n, _)) when n <> "" -> Some n
  | _ -> (
      match List.assoc_opt line t.unlabelled with
      | Some n -> Some n
      | None -> (
          match List.assoc_opt line t.sections with Some n when n <> "" -> Some n | _ -> None))

type segment = Plain of string | Num of string * string

let nbsp = "\u{A0}"

let callout w t refs =
  (* Runs of one kind share their word: "Figs. 2 and 3". *)
  let in_appendix id =
    match (t.appendix, List.assoc_opt id t.labels) with
    | Some a, Some (P.Sec, _, line) -> line > a
    | _ -> false
  in
  let word_of (kind, id) =
    match kind with
    | P.Fig -> w.fig
    | P.Tbl -> w.table
    | P.Eq -> w.eq
    | P.Sec -> if in_appendix id then w.appendix else w.section
  in
  let rec runs = function
    | [] -> []
    | r :: _ as l ->
        let rec take acc = function
          | x :: tl when word_of x = word_of r -> take (x :: acc) tl
          | tl -> (List.rev acc, tl)
        in
        let run, tl = take [] l in
        run :: runs tl
  in
  let num (kind, id) =
    let n = Option.value ~default:"??" (number t id) in
    Num (id, if kind = P.Eq then "(" ^ n ^ ")" else n)
  in
  let join sep items =
    let n = List.length items in
    List.concat
      (List.mapi
         (fun k x ->
           if k = 0 then [ x ]
           else if k = n - 1 then [ Plain (if n > 2 then ", " ^ sep ^ " " else " " ^ sep ^ " "); x ]
           else [ Plain ", "; x ])
         items)
  in
  let groups =
    List.map
      (fun run ->
        let one, several = word_of (List.hd run) in
        Plain ((if List.length run > 1 then several else one) ^ nbsp)
        :: join w.and_ (List.map num run))
      (runs refs)
  in
  match groups with
  | [] -> []
  | g :: rest -> g @ List.concat_map (fun g -> Plain (" " ^ w.and_ ^ " ") :: g) rest

(* ── Citations ── *)

type cited = {
  citations : ((P.cite list * bool * int) * B.citation) list;
  bibliography : B.reference list;
  error : string option;
}

let cite ~style ~language library (paper : P.t) =
  let groups = ref [] in
  P.walk
    (fun b ->
      List.iter
        (iter_inline (function
          | P.Cite { items; narrative; line } -> groups := (items, narrative, line) :: !groups
          | _ -> ()))
        (own b))
    paper.blocks;
  let groups = List.rev !groups in
  match library with
  | None -> { citations = []; bibliography = []; error = None }
  | Some lib -> (
      let to_bib (items, narrative, _) =
        List.map
          (fun (c : P.cite) ->
            {
              B.key = c.key;
              locator = (if String.trim c.locator = "" then None else Some (String.trim c.locator));
              mode =
                (if c.suppress then B.Suppress_author else if narrative then Narrative else Normal);
            })
          items
      in
      match B.format ~style ~language lib (List.map to_bib groups) with
      | Error e -> { citations = []; bibliography = []; error = Some e }
      | Ok f ->
          (* APA joins two authors with "&" inside parentheses and with the language's "and" in
             running text; hayagriva writes "&" in both. *)
          let and_ =
            match Lfm_base.Lang_tag.primary language with
            | "de" -> "und"
            | "fr" -> "et"
            | "es" -> "y"
            | _ -> "and"
          in
          let spell s amp =
            match String.index_opt s '(' with
            | Some k ->
                Lfm_base.Text.replace_all (String.sub s 0 k)
                  ~sub:(" " ^ amp ^ " ")
                  ~by:(" " ^ and_ ^ " ")
                ^ String.sub s k (String.length s - k)
            | None -> s
          in
          let narrative (_, n, _) (c : B.citation) =
            if n && style = B.Apa then
              { B.html = spell (spell c.html "&amp;") "&"; text = spell c.text "&" }
            else c
          in
          let citations =
            try List.map2 narrative groups f.citations with Invalid_argument _ -> []
          in
          {
            citations = (try List.combine groups citations with Invalid_argument _ -> []);
            bibliography = f.bibliography;
            error = None;
          })

let citation c items narrative line =
  List.find_map
    (fun ((i, n, l), r) -> if l = line && n = narrative && i = items then Some r else None)
    c.citations

(* ── Tests ── *)

let%fixture paper body = P.read ~lang:"en" ("---\ntitle: T\n---\n" ^ body)

let%fixture show segs =
  String.concat "" (List.map (function Plain s -> s | Num (_, n) -> "<" ^ n ^ ">") segs)
  |> Lfm_base.Text.replace_all ~sub:nbsp ~by:" "

let%test "sections are numbered by level, {-} and the abstract left out, appendices lettered" =
  let p =
    paper
      "## Abstract\n\n\
       Short.\n\n\
       # Introduction {#sec:intro}\n\n\
       ## Aim\n\n\
       ## Scope {#sec:scope}\n\n\
       ### Detail\n\n\
       # Methods\n\n\
       # Acknowledgments {-}\n\n\
       # Appendix {#appendix}\n\n\
       ## Survey {#sec:survey}\n\n\
       ### Items\n\n\
       ## Code\n"
  in
  let t = make p in
  List.map snd t.sections = [ ""; "1"; "1.1"; "1.2"; "1.2.1"; "2"; ""; ""; "A"; "A.1"; "B" ]
  && t.abstract_section = Some 4
  && number t "sec:scope" = Some "1.2"
  && show (callout (words "en") t [ (P.Sec, "sec:intro") ]) = "Section <1>"
  && show (callout (words "en") t [ (P.Sec, "sec:survey") ]) = "Appendix <A>"

let%test "figures, tables and equations count by first callout, then by appearance" =
  let p =
    paper
      "# Intro\n\n\
       See @fig:b and @fig:a, then [@tbl:t] and @eq:e.[^1]\n\n\
       ![First shown.](images/a.png){#fig:a}\n\n\
       ![Second shown.](images/b.png){#fig:b}\n\n\
       ![No label.](images/c.png)\n\n\
       $$ x $$ {#eq:e}\n\n\
       $$ y $$\n\n\
       | A |\n\
       |---|\n\
       | 1 |\n\
       : T. {#tbl:t}\n\n\
       [^1]: A note.\n"
  in
  let t = make p in
  let w = words "en" and de = words "de" in
  number t "fig:b" = Some "1"
  && number t "fig:a" = Some "2"
  && number t "tbl:t" = Some "1"
  && number t "eq:e" = Some "1"
  && List.map snd t.unlabelled = [ "3" ]
  && t.notes = [ ("1", 1) ]
  && show (callout w t [ (P.Fig, "fig:b"); (P.Fig, "fig:a") ]) = "Figs. <1> and <2>"
  && show (callout w t [ (P.Eq, "eq:e") ]) = "Eq. <(1)>"
  && show (callout de t [ (P.Tbl, "tbl:t"); (P.Fig, "fig:x") ]) = "Tab. <1> und Abb. <??>"
  && List.assoc "fig:b" t.first_callout = 6

let%test "a label defined twice is found at its second definition" =
  let p = paper "# A {#sec:a}\n\n# B {#sec:a}\n\n![x](i.png){#fig:x}\n\n![y](j.png){#fig:x}\n" in
  let t = make p in
  List.map fst t.duplicates = [ "sec:a"; "fig:x" ]

let%test "APA's running text joins two authors with the language's and, its parentheses with &" =
  let lib =
    match
      B.read B.Bibtex
        "@article{ziv1977,author={Ziv, J. and Lempel, A.},title={A universal algorithm for \
         sequential data compression},journal={IEEE Transactions on Information \
         Theory},year={1977},volume={23},number={3},pages={337--343}}"
    with
    | Ok l -> Some l
    | Error _ -> None
  in
  let c lang body =
    let p = P.read ~lang ("---\ntitle: T\n---\n" ^ body) in
    List.map
      (fun (_, (r : B.citation)) -> r.text)
      (cite ~style:B.Apa ~language:lang lib p).citations
  in
  c "en" "After @ziv1977 and [@ziv1977]." = [ "Ziv and Lempel (1977)"; "(Ziv & Lempel, 1977)" ]
  && List.hd (c "de" "Nach @ziv1977.") = "Ziv und Lempel (1977)"

let%test
    "a subsection before the first section is not numbered 0.1; the leading summary is no section" =
  let p =
    paper "## Executive summary\n\nShort.\n\n## Highlights\n\nA.\n\n# Problem\n\n## Arithmetic\n"
  in
  let t = make ~summary:true p in
  List.map snd t.sections = [ ""; ""; "1"; "1.1" ] && t.abstract_section = Some 4
