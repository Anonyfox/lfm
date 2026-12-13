open Lfm_base
module P = Lfm_lang.Markdown.Paper
module R = Paper_rules

type slot = { name : string; names : string list }

let slot name names = { name; names = List.map Refs.fold (name :: names) }

let introduction =
  slot "Introduction" [ "einleitung"; "einführung"; "introducción"; "background"; "hintergrund" ]

let methods =
  slot "Methods"
    [
      "method";
      "methodology";
      "materials and methods";
      "methoden";
      "methodik";
      "material und methoden";
      "méthodes";
      "méthodologie";
      "métodos";
      "metodología";
      "materiales y métodos";
    ]

let results = slot "Results" [ "ergebnisse"; "résultats"; "resultados"; "findings" ]
let discussion = slot "Discussion" [ "diskussion"; "discusión" ]

let conclusion =
  slot "Conclusion"
    [
      "conclusions"; "fazit"; "schlussfolgerung"; "schlussfolgerungen"; "conclusiones"; "conclusión";
    ]

let data =
  slot "Data availability"
    [
      "data availability statement";
      "availability of data";
      "data and code availability";
      "availability of data and materials";
      "datenverfügbarkeit";
      "verfügbarkeit der daten";
      "disponibilité des données";
      "disponibilidad de datos";
    ]

let funding =
  slot "Funding" [ "finanzierung"; "förderung"; "financement"; "financiación"; "financiamiento" ]

let conflicts =
  slot "Conflicts of interest"
    [
      "conflict of interest";
      "competing interests";
      "declaration of interests";
      "declaration of competing interest";
      "interessenkonflikt";
      "interessenkonflikte";
      "conflits d'intérêts";
      "conflit d'intérêts";
      "conflicto de intereses";
      "conflictos de intereses";
    ]

let registration =
  slot "Registration and protocol"
    [ "registration"; "protocol"; "registrierung"; "enregistrement"; "registro" ]

let outline = function
  | Plan.Empirical -> ([ introduction; methods; results; discussion ], [ conclusion ])
  | Plan.Systematic_review -> ([ introduction; methods; results; discussion ], [ conclusion ])
  | Plan.Review ->
      ( [
          slot "Introduction" [ "scope"; "einleitung"; "introducción"; "background" ];
          slot "Selection"
            [
              "methods";
              "method";
              "literature search";
              "search strategy";
              "scope and selection";
              "study selection";
              "selection of studies";
              "literaturrecherche";
              "auswahl";
              "sélection";
              "selección";
            ];
          slot "Open problems"
            [
              "open questions";
              "future directions";
              "future research";
              "outlook";
              "research agenda";
              "research gaps";
              "offene fragen";
              "offene probleme";
              "ausblick";
              "perspectives";
              "problèmes ouverts";
              "problemas abiertos";
              "direcciones futuras";
            ];
        ],
        [ conclusion ] )
  | Plan.Position ->
      ( [
          slot "Introduction" [ "thesis"; "einleitung"; "these"; "thèse"; "tesis"; "introducción" ];
          slot "Background" [ "context"; "hintergrund"; "contexte"; "antecedentes"; "contexto" ];
          slot "Counterarguments"
            [
              "counterargument";
              "objections";
              "alternative views";
              "criticisms";
              "limitations";
              "gegenargumente";
              "einwände";
              "objections et réponses";
              "contre-arguments";
              "contraargumentos";
              "objeciones";
            ];
          slot "Recommendations"
            [
              "implications";
              "policy recommendations";
              "empfehlungen";
              "recommandations";
              "recomendaciones";
            ];
        ],
        [ conclusion ] )
  | Plan.Whitepaper ->
      ( [
          slot "Problem"
            [
              "the problem";
              "problem statement";
              "challenge";
              "the challenge";
              "problemstellung";
              "ausgangslage";
              "problème";
              "problema";
            ];
          slot "Approach"
            [
              "solution";
              "the solution";
              "our approach";
              "proposed approach";
              "ansatz";
              "lösung";
              "approche";
              "enfoque";
              "solución";
            ];
          slot "Evidence"
            [
              "results";
              "findings";
              "case study";
              "case studies";
              "evaluation";
              "ergebnisse";
              "evidenz";
              "résultats";
              "preuves";
              "resultados";
              "evidencia";
            ];
          slot "Recommendations"
            [ "next steps"; "empfehlungen"; "recommandations"; "recomendaciones" ];
        ],
        [ conclusion ] )

let back_matter = function
  | Plan.Empirical -> [ data; funding; conflicts ]
  | Plan.Systematic_review -> [ registration; data; funding; conflicts ]
  | _ -> []

(* PRISMA 2020's subsections of Methods and of Results. *)
let prisma_methods =
  [
    slot "Eligibility criteria" [ "eligibility" ];
    slot "Information sources" [ "data sources" ];
    slot "Search strategy" [ "search" ];
    slot "Selection process" [ "study selection process"; "screening" ];
    slot "Data collection process" [ "data collection"; "data extraction" ];
    slot "Risk of bias assessment"
      [ "risk of bias"; "study risk of bias assessment"; "quality assessment" ];
    slot "Synthesis methods" [ "synthesis"; "data synthesis"; "statistical analysis" ];
  ]

let prisma_results =
  [
    slot "Study selection" [];
    slot "Study characteristics" [ "characteristics of included studies" ];
    slot "Risk of bias in studies" [ "risk of bias"; "quality of included studies" ];
    slot "Results of syntheses"
      [ "synthesis"; "results of synthesis"; "results of individual studies" ];
  ]

let methodology =
  slot "Methodology" [ "methods"; "method"; "methodik"; "méthodologie"; "metodología" ]

(* A heading's title folded, its own numbers dropped, cut at "and" into parts. *)
let parts text =
  let f = Refs.fold text in
  let words = String.split_on_char ' ' f in
  let words =
    match words with
    | w :: rest when w <> "" && String.for_all (fun c -> (c >= '0' && c <= '9') || c = '.') w ->
        rest
    | ws -> ws
  in
  let whole = String.concat " " words in
  let rec cut acc cur = function
    | [] -> List.rev (if cur = [] then acc else String.concat " " (List.rev cur) :: acc)
    | ("and" | "und" | "et" | "y") :: rest ->
        cut (if cur = [] then acc else String.concat " " (List.rev cur) :: acc) [] rest
    | w :: rest -> cut acc (w :: cur) rest
  in
  whole :: cut [] [] words

let matches s title =
  let ps = parts title in
  List.exists
    (fun p -> List.exists (fun n -> p = n || String.starts_with ~prefix:(n ^ " ") p) s.names)
    ps

type heading = { level : int; title : string; line : int }

let headings (paper : P.t) =
  List.filter_map
    (fun (b : P.block) ->
      match b.kind with
      | Heading { level; text; _ } -> Some { level; title = P.plain text; line = b.line }
      | _ -> None)
    paper.blocks

let structure ~kind ~file paper (front : Front.t) (n : Numbering.t) =
  let out = ref [] in
  let add line message fix = out := Rule.at R.structure file ~line message ~fix :: !out in
  List.iter (fun (line, m, fix) -> add line m fix) (Front.check ~kind paper front);
  (match kind with
  | None -> ()
  | Some k ->
      let name = Plan.noun k in
      let hs = headings paper in
      let before_appendix =
        List.filter
          (fun h ->
            h.level = 1 && Some h.line <> n.abstract_section
            && match n.appendix with Some a -> h.line < a | None -> true)
          hs
      in
      let required, _ = outline k in
      let order = String.concat ", " (List.map (fun s -> s.name) required) in
      let found =
        List.map
          (fun s ->
            ( s,
              List.find_map
                (fun (i, h) -> if matches s h.title then Some (i, h) else None)
                (List.mapi (fun i h -> (i, h)) before_appendix) ))
          required
      in
      let last = ref (-1) and last_name = ref "" in
      List.iter
        (fun (s, f) ->
          match f with
          | None ->
              add front.line
                (Printf.sprintf "The %s has no %s section." name s.name)
                (Printf.sprintf
                   "%s %s runs %s as # sections, in that order; write the %s section (a heading \
                    lfm reads as %s)."
                   (if String.contains "aeiou" name.[0] then "An" else "A")
                   name order s.name (Text.quote s.name))
          | Some (i, h) ->
              if i < !last then
                add h.line
                  (Printf.sprintf "%s comes before %s; %s %s runs %s." s.name !last_name
                     (if String.contains "aeiou" name.[0] then "an" else "a")
                     name order)
                  "Move the section to its place in the outline."
              else (
                last := i;
                last_name := s.name))
        found;
      (* PRISMA 2020's subsections. *)
      if k = Plan.Systematic_review then
        List.iter
          (fun (parent, subs) ->
            match List.find_opt (fun h -> h.level = 1 && matches parent h.title) hs with
            | None -> ()
            | Some p ->
                let next =
                  match List.find_opt (fun h -> h.level = 1 && h.line > p.line) hs with
                  | Some h -> h.line
                  | None -> max_int
                in
                let inside =
                  List.filter (fun h -> h.level >= 2 && h.line > p.line && h.line < next) hs
                in
                List.iter
                  (fun s ->
                    if not (List.exists (fun h -> matches s h.title) inside) then
                      add p.line
                        (Printf.sprintf "%s has no %s subsection, which PRISMA 2020 asks for."
                           parent.name s.name)
                        (Printf.sprintf
                           "Write ## %s under # %s and report what PRISMA 2020's item asks there."
                           s.name parent.name))
                  subs)
          [ (methods, prisma_methods); (results, prisma_results) ];
      if k = Plan.Whitepaper then begin
        let in_appendix =
          match n.appendix with
          | Some a -> List.exists (fun h -> h.line > a && matches methodology h.title) hs
          | None -> false
        in
        if not in_appendix then
          add front.line "The whitepaper has no methodology appendix."
            "Close it with # Appendix {#appendix} and a ## Methodology section: the data, its \
             sources and dates, and how the evidence was produced."
      end;
      List.iter
        (fun s ->
          if not (List.exists (fun h -> matches s h.title) hs) then
            add front.line
              (Printf.sprintf "The %s does not state its %s." name (String.lowercase_ascii s.name))
              (Printf.sprintf
                 "Add an unnumbered section # %s {-} after the discussion and state it plainly."
                 s.name))
        (back_matter k));
  List.rev !out

(* ── Length and sources by kind ── *)

let words_of (l : P.inline list) = Lfm_lang.Split.word_count (P.plain l)

let length ~(plan : Plan.t) ~file ~concept (paper : P.t) (n : Numbering.t) =
  match plan.kind with
  | None -> []
  | Some k ->
      let out = ref [] in
      let add ?(file = file) line message fix =
        out := Rule.at R.length file ~line message ~fix :: !out
      in
      let name = Plan.noun k in
      let article = if String.contains "aeiou" name.[0] then "an" else "a" in
      (* The words of each level-one section, the body's before the appendix and past the
         abstract. *)
      let sections = ref [] and current = ref None and body = ref 0 in
      let in_body = ref true and in_abstract = ref false in
      List.iter
        (fun (top : P.block) ->
          (match top.kind with
          | Heading _ when Some top.line = n.abstract_section ->
              in_abstract := true;
              current := None
          | Heading { level; text; id; _ } ->
              in_abstract := false;
              if id = Some "appendix" then in_body := false;
              if level = 1 then (
                let entry = (P.plain text, top.line, ref 0) in
                sections := entry :: !sections;
                current := Some entry)
          | _ -> ());
          if not !in_abstract then
            P.walk
              (fun (b : P.block) ->
                match b.kind with
                | Para l | Footnote { text = l; _ } ->
                    let w = words_of l in
                    if !in_body then body := !body + w;
                    Option.iter (fun (_, _, c) -> c := !c + w) !current
                | _ -> ())
              [ top ])
        paper.blocks;
      let min = Plan.min_words k in
      if !body < min then
        add 1
          (Printf.sprintf "The paper's body has %s words; %s %s runs at least %s."
             (Numbers.count !body) article name (Numbers.count min))
          "Write what each Outline row needs: the methods in full, the results with their numbers, \
           a discussion that interprets them; raise the rows' words first.";
      let cited = Hashtbl.create 32 in
      P.iter_inlines
        (function
          | P.Cite { items; _ } ->
              List.iter (fun (c : P.cite) -> Hashtbl.replace cited c.key ()) items
          | _ -> ())
        paper.blocks;
      let refs = Hashtbl.length cited and least = Plan.min_references k in
      if refs < least then
        add 1
          (Printf.sprintf "The paper cites %d references; %s %s cites at least %d." refs article
             name least)
          "Find the work the claims rest on and the work that disagrees, read it, fetch each with \
           lfm paper cite and cite it where the text relies on it.";
      List.iter
        (fun (row : Plan.section) ->
          if row.words > 0 then
            match
              List.find_opt
                (fun (title, _, _) ->
                  match (parts title, parts row.title) with a :: _, b :: _ -> a = b | _ -> false)
                !sections
            with
            | None ->
                add ~file:concept row.line
                  (Printf.sprintf
                     "The Outline plans the section %s; the paper has no # section of that title."
                     (Text.quote row.title))
                  "Write the section under the row's title, or change the row first."
            | Some (_, line, words) ->
                let lo = int_of_float (float_of_int row.words *. (1. -. Plan.tolerance))
                and hi = int_of_float (float_of_int row.words *. (1. +. Plan.tolerance)) in
                if !words < lo || !words > hi then
                  add line
                    (Printf.sprintf
                       "The section %s has %s words; its Outline row plans %s (%s to %s)."
                       (Text.quote row.title) (Numbers.count !words) (Numbers.count row.words)
                       (Numbers.count lo) (Numbers.count hi))
                    (if !words < lo then
                       "Write what the row's argument needs, or lower the row's words if the plan \
                        changed."
                     else
                       "Cut what the row's argument does not need, or raise the row's words if the \
                        plan changed."))
        plan.outline;
      List.rev !out

(* ── Figures, tables, equations ── *)

let figures ~file (paper : P.t) (n : Numbering.t) =
  let out = ref [] in
  let add line message fix = out := Rule.at R.figures file ~line message ~fix :: !out in
  List.iter
    (fun (id, line) ->
      add line
        (Printf.sprintf "The label %s is defined twice." (Text.quote id))
        "Give every figure, table, equation and section its own label.")
    n.duplicates;
  let kind_word = function
    | P.Fig -> "figure"
    | P.Tbl -> "table"
    | P.Eq -> "equation"
    | P.Sec -> "section"
  in
  P.iter_inlines
    (function
      | P.Ref { refs; line } ->
          List.iter
            (fun (kind, id) ->
              match List.assoc_opt id n.labels with
              | Some (k, _, _) when k = kind -> ()
              | _ ->
                  add line
                    (Printf.sprintf "The cross-reference @%s names no %s." id (kind_word kind))
                    (Printf.sprintf "Label the %s {#%s}, or correct the reference." (kind_word kind)
                       id))
            refs
      | _ -> ())
    paper.blocks;
  List.iter
    (fun (id, (kind, number, line)) ->
      if kind <> P.Sec then
        let what =
          Printf.sprintf "%s %s"
            (String.capitalize_ascii (kind_word kind))
            (if number = "" then Text.quote id else number)
        in
        match List.assoc_opt id n.first_callout with
        | None ->
            add line
              (Printf.sprintf "%s (%s) is never called out in the text." what id)
              (if kind = P.Eq then
                 Printf.sprintf
                   "Refer to it where the text uses it, as @%s, or drop its label: only equations \
                    the text refers to are numbered."
                   id
               else
                 Printf.sprintf
                   "Refer to it where the text relies on it, as @%s, before it appears: readers \
                    meet every %s through the text."
                   id (kind_word kind))
        | Some c when c > line && kind <> P.Eq ->
            add line
              (Printf.sprintf "%s (%s) appears before its first callout at line %d." what id c)
              "Move it after the paragraph that first refers to it; it floats to the top of the \
               next column."
        | Some _ -> ())
    n.labels;
  P.walk
    (fun (b : P.block) ->
      let check what caption id =
        if String.trim (P.plain caption) = "" then
          add b.line
            (Printf.sprintf "The %s has no caption." what)
            (Printf.sprintf "Write a caption that says what the %s shows, as a sentence." what);
        if id = None then
          add b.line
            (Printf.sprintf "The %s has no label, so the text cannot call it out." what)
            (Printf.sprintf "Label it {#%s:<name>} and refer to it as @%s:<name>."
               (if what = "table" then "tbl" else "fig")
               (if what = "table" then "tbl" else "fig"))
      in
      match b.kind with
      | Figure { caption; id; _ } | Chart { caption; id; _ } -> check "figure" caption id
      | Table { caption; id; _ } -> check "table" caption id
      | _ -> ())
    paper.blocks;
  List.rev !out

(* ── Writing ── *)

(* A block's text as the writing checks read it: a citation as \001, a cross-reference as \003,
   math and code as a space, notes dropped. *)
let rec flat b (l : P.inline list) =
  List.iter
    (function
      | P.Text s -> Buffer.add_string b s
      | Emph l | Strong l -> flat b l
      | Link { text; _ } -> flat b text
      | Code _ | Math _ -> Buffer.add_string b " x "
      | Cite _ -> Buffer.add_char b '\001'
      | Ref _ -> Buffer.add_char b '\003'
      | Note _ -> ())
    l

let flat_text l =
  let b = Buffer.create 256 in
  flat b l;
  (* No-break and thin spaces read as spaces. *)
  List.fold_left
    (fun s sp -> Text.replace_all s ~sub:sp ~by:" ")
    (Buffer.contents b)
    [ "\u{A0}"; "\u{202F}"; "\u{2009}" ]

(* The prose of a paper, block by block in order, with the level-one section each sits in. *)
let prose (paper : P.t) =
  let out = ref [] in
  let section = ref "" in
  List.iter
    (fun (top : P.block) ->
      (match top.kind with Heading { level = 1; text; _ } -> section := P.plain text | _ -> ());
      P.walk
        (fun (b : P.block) ->
          match b.kind with
          | Para l | Footnote { text = l; _ } -> out := (!section, b.line, flat_text l) :: !out
          | Figure { caption; _ } | Chart { caption; _ } | Table { caption; _ } ->
              out := (!section, b.line, flat_text caption) :: !out
          | _ -> ())
        [ top ])
    paper.blocks;
  List.rev !out

(* Abbreviations every reader of a paper knows, and units. *)
let known_abbreviations =
  [
    "US";
    "USA";
    "UK";
    "EU";
    "UN";
    "DNA";
    "RNA";
    "PDF";
    "HTML";
    "URL";
    "ID";
    "OK";
    "AM";
    "PM";
    "AD";
    "BC";
    "SD";
    "SE";
    "SEM";
    "CI";
    "OR";
    "RR";
    "HR";
    "IQR";
    "ANOVA";
    "DOI";
    "ISBN";
    "ISSN";
    "ISO";
    "IEEE";
    "ACM";
    "CPU";
    "GPU";
    "RAM";
    "KB";
    "MB";
    "GB";
    "TB";
    "USD";
    "EUR";
    "GBP";
    "HTTP";
    "HTTPS";
    "ASCII";
    "UTF";
    "GPS";
    "TV";
    "NASA";
    "WHO";
    "OECD";
    "GDP";
    "CEO";
    "PC";
    "BMI";
    "MRI";
    "HIV";
    "AIDS";
    "DC";
    "AC";
    "UV";
    "IR";
    "PH";
    "ATP";
    "NA";
    "IT";
    "AI";
    "OS";
    "RFC";
    "MIT";
    "BSD";
    "GPL";
    "ZIP";
    "PNG";
    "JPEG";
    "GIF";
    "SVG";
    "XML";
    "CSV";
  ]

let roman s = String.for_all (fun c -> String.contains "IVXLCDM" c) s

(* Each all-capital token of 2 to 6 letters (a plural s allowed), and whether it stands as "(ABBR)",
   its definition. *)
let abbreviations text =
  let n = String.length text in
  let out = ref [] in
  let upper c = c >= 'A' && c <= 'Z' in
  let letter c = (c >= 'a' && c <= 'z') || upper c || Char.code c >= 0x80 in
  let i = ref 0 in
  while !i < n do
    if
      upper text.[!i]
      && (!i = 0 || not (letter text.[!i - 1] || (text.[!i - 1] >= '0' && text.[!i - 1] <= '9')))
    then (
      let j = ref !i in
      while !j < n && upper text.[!j] do
        incr j
      done;
      let len = !j - !i in
      let tok = String.sub text !i len in
      let e = if !j < n && text.[!j] = 's' then !j + 1 else !j in
      let ends_clean =
        e >= n || not (letter text.[e] || (text.[e] >= '0' && text.[e] <= '9') || text.[e] = '-')
      in
      if
        len >= 2 && len <= 6 && ends_clean
        && (not (roman tok))
        && not (List.mem tok known_abbreviations)
      then begin
        let defined =
          !i > 0
          && text.[!i - 1] = '('
          && e < n
          && (text.[e] = ')' || text.[e] = ';' || text.[e] = ',')
        in
        out := (tok, defined) :: !out
      end;
      i := e)
    else incr i
  done;
  List.rev !out

(* Statistics as APA 7 writes them; every style writes p = .000 as p < .001. *)
let stat_patterns ~apa =
  [
    ( {|(?:^|[^\p{L}\p{N}])p\s*=\s*0?[.,]0+(?:[^\p{N}]|$)|},
      "A p value of zero is written as p < .001.",
      "Write p < .001: no test gives a p of zero." );
  ]
  @
  if not apa then []
  else
    [
      ( {|(?:^|[^\p{L}\p{N}])[pP]\s*[=<>≤≥]\s*0[.,][0-9]|},
        "A p value has a leading zero.",
        "Write p = .03: APA 7 drops the zero before values that cannot exceed 1." );
      ( {|(?:^|[^\p{L}\p{N}])r\s*(?:\([0-9]+\))?\s*=\s*[−-]?0[.,][0-9]|},
        "A correlation has a leading zero.",
        "Write r = .45: a correlation cannot exceed 1, so APA 7 drops the zero." );
      ( {|R(?:²|\^2|2)\s*=\s*0[.,][0-9]|},
        "R² has a leading zero.",
        "Write R² = .41: APA 7 drops the zero before values that cannot exceed 1." );
      ( {|(?:^|[^\p{L}\p{N}])p\s*<\s*0?[.,]0[15](?:[^\p{N}]|$)|},
        "A p value is reported against a threshold.",
        "Report the exact p (p = .023); only values below .001 are written p < .001." );
      ( {|CI\s*[:=]?\s*\(|},
        "A confidence interval is in parentheses.",
        "Write 95% CI [0.21, 0.58]: APA 7 puts the limits in brackets." );
    ]

let argued =
  [ introduction; discussion; slot "Background" [ "hintergrund"; "antecedentes"; "contexte" ] ]

let clip s =
  let s =
    String.trim (Text.replace_all (Text.replace_all s ~sub:"\001" ~by:"") ~sub:"\003" ~by:"")
  in
  Utf8.clip 90 s

let writing ~lang ~style ~file paper =
  let texts = prose paper in
  let out = ref [] in
  let add line message fix = out := Rule.at R.writing file ~line message ~fix :: !out in
  (* Abbreviations: the first use and the definition of each. *)
  let first_use = Hashtbl.create 16 and defined_at = Hashtbl.create 16 in
  let order = ref [] and seq = ref 0 in
  List.iter
    (fun (_, line, t) ->
      List.iter
        (fun (tok, def) ->
          incr seq;
          if def then (
            if not (Hashtbl.mem defined_at tok) then Hashtbl.replace defined_at tok (!seq, line))
          else if not (Hashtbl.mem first_use tok) then (
            Hashtbl.replace first_use tok (!seq, line);
            order := tok :: !order))
        (abbreviations t))
    texts;
  let abbr =
    List.filter_map
      (fun tok ->
        let at, use = Hashtbl.find first_use tok in
        match Hashtbl.find_opt defined_at tok with
        | Some (d, _) when d <= at -> None
        | Some (_, d) ->
            Some
              ( use,
                Printf.sprintf "%s is used before its definition at line %d." tok d,
                Printf.sprintf "Define it at its first use: the full term, then (%s)." tok )
        | None ->
            Some
              ( use,
                Printf.sprintf "%s is never defined." tok,
                Printf.sprintf
                  "Write the full term at its first use, followed by (%s); a reader outside the \
                   field cannot look it up."
                  tok ))
      (List.rev !order)
  in
  List.iteri (fun k (l, m, f) -> if k < 10 then add l m f) abbr;
  (* Statistics. *)
  let pats = stat_patterns ~apa:(style = Lfm_native.Bib.Apa) in
  (match
     Lfm_native.Regex.scan
       (List.map (fun (p, _, _) -> p) pats)
       (List.map (fun (_, _, t) -> t) texts)
   with
  | Ok results ->
      let count = ref 0 in
      Array.iteri
        (fun k r ->
          let _, message, fix = List.nth pats k in
          match r with
          | Ok per_text ->
              Array.iteri
                (fun j hits ->
                  if hits <> [] && !count < 10 then (
                    incr count;
                    let _, line, _ = List.nth texts j in
                    add line message fix))
                per_text
          | Error _ -> ())
        results
  | Error _ -> ());
  (* The tells of generated text (Lfm_lang.Tells): stock phrases, marked words, repeats. *)
  let count = ref 0 in
  let lines = Array.of_list (List.map (fun (_, line, _) -> line) texts) in
  List.iter
    (fun (h : Lfm_lang.Tells.hit) ->
      if !count < 10 then (
        incr count;
        add lines.(h.text) (Lfm_lang.Tells.message h) (Lfm_lang.Tells.fix h.kind)))
    (Lfm_lang.Tells.scan
       ~kinds:Lfm_lang.Tells.[ Stock; Marked; Repeated ]
       ~lang
       (List.map (fun (_, _, t) -> t) texts));
  (* Claims of what studies show, with no citation in the sentence. *)
  let argued_sentences =
    List.concat_map
      (fun (section, line, t) ->
        if List.exists (fun s -> matches s section) argued then
          List.filter_map
            (fun sentence ->
              if String.contains sentence '\001' then None else Some (line, sentence))
            (Lfm_lang.Split.sentence_texts ~lang t)
        else [])
      texts
  in
  let claimed = Lfm_lang.Tells.claims ~lang (List.map snd argued_sentences) in
  let count = ref 0 in
  List.iteri
    (fun k (line, sentence) ->
      if claimed.(k) <> None && !count < 10 then (
        incr count;
        add line
          (Printf.sprintf "%s claims what research shows without citing it."
             (Text.quote (clip sentence)))
          "Cite the work that shows it ([@key], fetched with lfm paper cite), or state it as the \
           paper's own finding with its evidence."))
    argued_sentences;
  List.rev !out

(* ── What a reader reads ── *)

let texts (paper : P.t) (front : Front.t) =
  let fl = front.line in
  let line k = match List.assoc_opt k front.lines with Some l -> l | None -> fl in
  [ (line "title", front.title, true); (line "subtitle", front.subtitle, false) ]
  @ List.concat_map
      (fun (a : Front.author) -> [ (a.line, a.name, false); (a.line, a.affiliation, false) ])
      front.authors
  @ [
      (line "abstract", front.abstract, false);
      (line "keywords", String.concat ", " front.keywords, false);
    ]
  @
  let out = ref [] in
  P.walk
    (fun (b : P.block) ->
      let add heading l = out := (b.line, P.plain l, heading) :: !out in
      match b.kind with
      | Heading { text; _ } -> add true text
      | Para l | Footnote { text = l; _ } -> add false l
      | Figure { caption; _ } | Chart { caption; _ } -> add false caption
      | Table { table; caption; _ } ->
          add false caption;
          List.iter (add true) table.head;
          List.iter (List.iter (add false)) table.rows
      | Equation _ | Listing _ | List _ | Quote _ -> ())
    paper.blocks;
  List.filter (fun (_, t, _) -> String.trim t <> "") (List.rev !out)

let meta ~lang ~file paper (front : Front.t) =
  let about_ai =
    Lfm_lang.Leak.names_ai ~lang (front.title ^ ". " ^ String.concat ", " front.keywords)
  in
  Lfm_deliver.Meta.findings ~lang ~about_ai ~what:"The paper"
    (List.map (fun (line, t, _) -> (Diagnostic.file ~line file, t)) (texts paper front))

let coverage ~file ~(text : Lfm_office.Sfnt.face option) ~(heading : Lfm_office.Sfnt.face option)
    paper front =
  let missing = Hashtbl.create 8 in
  let order = ref [] in
  let head = match heading with Some _ -> heading | None -> text in
  List.iter
    (fun (line, s, is_heading) ->
      match if is_heading then head else text with
      | None -> ()
      | Some (f : Lfm_office.Sfnt.face) ->
          let i = ref 0 in
          while !i < String.length s do
            let c, n = Utf8.decode s !i in
            if
              c > 0x20 && Uchar.is_valid c
              && (not (Lfm_office.Sfnt.covers f (Uchar.of_int c)))
              && not (Hashtbl.mem missing (f.family, c))
            then (
              Hashtbl.replace missing (f.family, c) line;
              order := (f.family, c, line) :: !order);
            i := !i + max 1 n
          done)
    (texts paper front);
  List.rev_map
    (fun (fam, c, line) ->
      let b = Buffer.create 4 in
      Buffer.add_utf_8_uchar b (Uchar.of_int c);
      Rule.at R.faces file ~line
        (Printf.sprintf "%s does not draw %s (U+%04X)." fam (Text.quote (Buffer.contents b)) c)
        ~fix:
          "The reader sees another font fill it in; write it differently or pick a family that has \
           it.")
    !order

let machine ?model ~lang ~file (paper : P.t) =
  let blocks =
    List.filter_map
      (fun (b : P.block) ->
        match b.kind with
        | Para l ->
            let t = String.trim (P.plain l) in
            if t = "" then None else Some (t, Diagnostic.file ~line:b.line file)
        | _ -> None)
      paper.blocks
    |> Array.of_list
  in
  if Array.length blocks = 0 then []
  else
    match Lfm_lang.Machine.analyze ?model [ (lang, Array.to_list (Array.map fst blocks)) ] with
    | Error e ->
        [
          Rule.report Base_rules.internal
            ("copy.machine could not read the paper: " ^ e)
            ~fix:"Report this to lfm with the paper that caused it.";
        ]
    | Ok [ r ] -> (
        match Lfm_check.Site.machine_finding ~justify:false r blocks with
        | None -> []
        | Some (at, message, fix) ->
            [
              Rule.report R.writing ~at message
                ~fix:
                  (fix
                  ^ Printf.sprintf " Check the rewrite with lfm tools slop %s."
                      (Fs.relative ~base:(Sys.getcwd ()) file));
            ])
    | Ok _ -> []

(* ── Tests ── *)

let%fixture paper body =
  P.read ~lang:"en"
    ("---\n\
      title: T\n\
      keywords: [a, b, c]\n\
      authors:\n\
     \  - name: A B\n\
     \    affiliation: X\n\
     \    email: a@x.org\n\
     \    corresponding: true\n\
      ---\n" ^ body)

let%fixture messages ds = List.map (fun (d : Diagnostic.t) -> d.message) ds
let%fixture front p = fst (Front.read p)

let%fixture structure_of ?(kind = Plan.Empirical) body =
  let p = paper body in
  let n = Numbering.make p in
  List.filter
    (fun m -> not (Text.contains m "abstract"))
    (messages (structure ~kind:(Some kind) ~file:"paper.md" p (front p) n))

let%fixture empirical =
  "# Introduction\n\n\
   A.\n\n\
   # Methods\n\n\
   B.\n\n\
   # Results\n\n\
   C.\n\n\
   # Discussion\n\n\
   D.\n\n\
   # Data availability {-}\n\n\
   E.\n\n\
   # Funding {-}\n\n\
   F.\n\n\
   # Competing interests {-}\n\n\
   None.\n"

let%test
    "an empirical paper's IMRaD outline and statements pass; a missing or misplaced section is \
     found" =
  structure_of empirical = []
  && structure_of (Text.replace_all empirical ~sub:"# Methods" ~by:"## Methods")
     = [ "The empirical paper has no Methods section." ]
  && structure_of (Text.replace_all empirical ~sub:"# Funding {-}\n\nF.\n\n" ~by:"")
     = [ "The empirical paper does not state its funding." ]
  && structure_of (Text.replace_all empirical ~sub:"# Methods" ~by:"# 2 Materials and Methods") = []
  && structure_of
       (Text.replace_all empirical ~sub:"# Results\n\nC.\n\n# Discussion"
          ~by:"# Results and discussion")
     = []

let%test "sections out of order are found at the later one" =
  let ms =
    structure_of
      (Text.replace_all empirical ~sub:"# Results\n\nC.\n\n# Discussion\n\nD."
         ~by:"# Discussion\n\nD.\n\n# Results\n\nC.")
  in
  match ms with [ m ] -> Text.contains m "Discussion comes before Results" | _ -> false

let%test "a whitepaper needs its methodology appendix; a systematic review PRISMA's subsections" =
  let wp =
    "## Executive summary\n\n\
     S.\n\n\
     # The problem\n\n\
     A.\n\n\
     # Our approach\n\n\
     B.\n\n\
     # Evidence\n\n\
     C.\n\n\
     # Recommendations\n\n\
     D.\n"
  in
  structure_of ~kind:Plan.Whitepaper wp = [ "The whitepaper has no methodology appendix." ]
  && structure_of ~kind:Plan.Whitepaper (wp ^ "\n# Appendix {#appendix}\n\n## Methodology\n\nM.\n")
     = []
  && List.length
       (List.filter
          (fun m -> Text.contains m "PRISMA")
          (structure_of ~kind:Plan.Systematic_review
             (empirical ^ "\n# Registration and protocol {-}\n\nR.\n")))
     = 11

let%fixture figs body =
  let p = paper body in
  messages (figures ~file:"paper.md" p (Numbering.make p))

let%test "figures: callouts before they appear, labels resolve, captions present" =
  figs "As @fig:a shows.\n\n![A thing.](images/a.png){#fig:a}\n" = []
  && figs "![A thing.](images/a.png){#fig:a}\n\nAs @fig:a shows.\n"
     = [ "Figure 1 (fig:a) appears before its first callout at line 12." ]
  && figs "As @fig:b shows.\n\n![A thing.](images/a.png){#fig:a}\n"
     = [
         "The cross-reference @fig:b names no figure.";
         "Figure 1 (fig:a) is never called out in the text.";
       ]
  && figs "See @tbl:t.\n\n| A |\n|---|\n| 1 |\n: {#tbl:t}\n" = [ "The table has no caption." ]
  && figs "![A thing.](images/a.png)\n"
     = [ "The figure has no label, so the text cannot call it out." ]

let%fixture write ?(style = Lfm_native.Bib.Apa) body =
  messages (writing ~lang:"en" ~style ~file:"paper.md" (paper body))

let%test "abbreviations: defined at first use passes; used before or never defined warns" =
  write "We used the Lempel–Ziv (LZ) family. LZ codes repeat." = []
  && write "LZ codes repeat. We used the Lempel–Ziv (LZ) family."
     = [ "LZ is used before its definition at line 10." ]
  && write "The QXZ trial ran in 2020 and PDF files, Table II and the WHO stay quiet."
     = [ "QXZ is never defined." ]

let%test "statistics: APA's forms, and p = .000 in every style" =
  write "The effect held, t(40) = 2.1, p = .041, r = .32, 95% CI [0.1, 0.5]." = []
  && write "The effect held, p = 0.041." = [ "A p value has a leading zero." ]
  && write "The effect held, p < .05." = [ "A p value is reported against a threshold." ]
  && write "It held, r = 0.32." = [ "A correlation has a leading zero." ]
  && write "It held, 95% CI (0.1, 0.5)." = [ "A confidence interval is in parentheses." ]
  && write ~style:Lfm_native.Bib.Ieee "It held, p = 0.041." = []
  && write ~style:Lfm_native.Bib.Ieee "It held, p = .000."
     = [ "A p value of zero is written as p < .001." ]

let%test "excess vocabulary warns at its line; plain words stay quiet" =
  write "This study delves into compression."
  = [ "\"delves into\" is a stock phrase of generated text." ]
  && write "This study delves deeply, notably into compression."
     = [
         "\"delves\" is a word generated text overuses.";
         "\"notably\" is a word generated text overuses.";
       ]
  && write "This study measures compression; the model was delivered." = []

let%test "a claim of what studies show needs a citation in the introduction, not in the results" =
  let intro = "# Introduction\n\nStudies show that sleep helps. Studies show it again [@a].\n" in
  let res = "# Results\n\nStudies show that sleep helps.\n" in
  (match write intro with [ m ] -> Text.contains m "Studies show that sleep helps." | _ -> false)
  && write res = []

let%test "deliver.meta reads every text; hedging stays" =
  let p =
    paper
      "# Introduction\n\n\
       The effect may be smaller in older adults.\n\n\
       This paper was written with ChatGPT.\n"
  in
  match meta ~lang:"en" ~file:"paper.md" p (front p) with
  | [ d ] -> (
      Rule_id.to_string d.rule = "deliver.meta"
      && match d.location with Some l -> l.at <> None | None -> false)
  | _ -> false

let%fixture plan_of ?(kind = "empirical") outline =
  fst
    (Plan.read
       (String.concat "\n"
          [
            "# Paper: T";
            "## Thesis";
            "Students who sleep seven hours before an exam score higher than those who study all \
             night.";
            "## Kind";
            kind;
            "## Outline";
            "| Section | Argument | Words |";
            "| --- | --- | --- |";
            outline;
            "## Evidence";
            "- data/scores.csv: 412 students, two semesters";
            "## Look";
            "Text font: Lora";
          ]))

let%fixture lengths ?kind outline body =
  let p = paper body in
  messages
    (length ~plan:(plan_of ?kind outline) ~file:"paper.md" ~concept:"concept.md" p
       (Numbering.make p))

let%fixture words n = String.concat " " (List.init n (fun _ -> "word"))
let%fixture cites n = String.concat "; " (List.init n (fun k -> Printf.sprintf "@r%d" k))

let%test "length is paper.length's warning, never paper.structure's" =
  let p = paper (Printf.sprintf "# Introduction\n\n%s.\n" (words 10)) in
  let ds =
    length
      ~plan:(plan_of "| Introduction | Why sleep matters for exams | 3000 |")
      ~file:"paper.md" ~concept:"concept.md" p (Numbering.make p)
  in
  ds <> []
  && List.for_all
       (fun (d : Diagnostic.t) ->
         Rule_id.to_string d.rule = "paper.length" && d.severity = Severity.Warning)
       ds

let%test "length: the body's words and the references by kind, each section near its row" =
  let full = Printf.sprintf "# Introduction\n\n%s [%s].\n" (words 3000) (cites 15) in
  lengths "| Introduction | Why sleep matters for exams | 3000 |" full = []
  && lengths "| Introduction | Why sleep matters for exams | 3000 |"
       (Printf.sprintf "# Introduction\n\n%s [%s].\n" (words 2999) (cites 14))
     = [
         "The paper's body has 2,999 words; an empirical paper runs at least 3,000.";
         "The paper cites 14 references; an empirical paper cites at least 15.";
       ]
  && lengths ~kind:"position" "| Introduction | Why sleep matters for exams | 2500 |"
       (Printf.sprintf "# Introduction\n\n%s [%s].\n" (words 2500) (cites 12))
     = []
  && lengths "| Introduction | Why sleep matters for exams | 1500 |" full
     = [
         "The section \"Introduction\" has 3,000 words; its Outline row plans 1,500 (900 to 2,100).";
       ]
  && lengths
       "| Introduction | Why sleep matters for exams | 3000 |\n\
        | Methods | How it was measured | 100 |"
       full
     = [ "The Outline plans the section \"Methods\"; the paper has no # section of that title." ]
