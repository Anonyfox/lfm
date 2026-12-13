open Lfm_base
module P = Lfm_lang.Markdown.Paper

type entry = { key : string; typ : string; fields : (string * string * int) list; line : int }
type problem = { line : int; message : string; hint : string }

(* ── Reading ── *)

let name_char c =
  match c with
  | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '-' | ':' | '.' | '/' | '+' | '\'' -> true
  | _ -> false

let space c = c = ' ' || c = '\t' || c = '\n' || c = '\r'

let parse src =
  let n = String.length src in
  let problems = ref [] in
  let entries = ref [] in
  let macros = Hashtbl.create 8 in
  List.iter
    (fun (m, v) -> Hashtbl.replace macros m v)
    [
      ("jan", "1");
      ("feb", "2");
      ("mar", "3");
      ("apr", "4");
      ("may", "5");
      ("jun", "6");
      ("jul", "7");
      ("aug", "8");
      ("sep", "9");
      ("oct", "10");
      ("nov", "11");
      ("dec", "12");
    ];
  (* Lines by offset, asked in any order: a table of line starts, searched by halves. *)
  let starts =
    let l = ref [ 0 ] in
    String.iteri (fun i c -> if c = '\n' then l := (i + 1) :: !l) src;
    Array.of_list (List.rev !l)
  in
  let line_of off =
    let lo = ref 0 and hi = ref (Array.length starts - 1) in
    while !lo < !hi do
      let mid = (!lo + !hi + 1) / 2 in
      if starts.(mid) <= off then lo := mid else hi := mid - 1
    done;
    !lo + 1
  in
  let add off message hint = problems := { line = line_of off; message; hint } :: !problems in
  let skip_space i =
    let i = ref i in
    while !i < n && space src.[!i] do
      incr i
    done;
    !i
  in
  let word i =
    let j = ref i in
    while !j < n && name_char src.[!j] do
      incr j
    done;
    (String.sub src i (!j - i), !j)
  in
  (* A braced value from [i] (the '{'), nesting counted: its inside and the index after it. *)
  let braced i =
    let depth = ref 1 and j = ref (i + 1) in
    while !j < n && !depth > 0 do
      (match src.[!j] with '\\' -> incr j | '{' -> incr depth | '}' -> decr depth | _ -> ());
      incr j
    done;
    if !depth = 0 then Some (String.sub src (i + 1) (!j - i - 2), !j) else None
  in
  let quoted i =
    let depth = ref 0 and j = ref (i + 1) in
    while !j < n && not (src.[!j] = '"' && !depth = 0) do
      (match src.[!j] with
      | '\\' -> incr j
      | '{' -> incr depth
      | '}' -> depth := max 0 (!depth - 1)
      | _ -> ());
      incr j
    done;
    if !j < n then Some (String.sub src (i + 1) (!j - i - 1), !j + 1) else None
  in
  (* A value: parts joined by #, each braced, quoted, a number or a macro. [close] ends the entry. *)
  let value i close =
    let rec part i acc =
      let i = skip_space i in
      if i >= n then None
      else
        let piece =
          match src.[i] with
          | '{' -> braced i
          | '"' -> quoted i
          | c when name_char c ->
              let w, j = word i in
              Some
                ( (match Hashtbl.find_opt macros (String.lowercase_ascii w) with
                  | Some v -> v
                  | None -> w),
                  j )
          | _ -> None
        in
        match piece with
        | None -> None
        | Some (v, j) ->
            let j' = skip_space j in
            if j' < n && src.[j'] = '#' then part (j' + 1) (acc ^ v) else Some (acc ^ v, j)
    in
    ignore close;
    part i ""
  in
  (* Fields from [i] to the entry's [close]: name = value, comma-separated. *)
  let rec fields i close acc =
    let i = skip_space i in
    if i >= n then (List.rev acc, n, false)
    else if src.[i] = close then (List.rev acc, i + 1, true)
    else if src.[i] = ',' then fields (i + 1) close acc
    else
      let name, j = word i in
      if name = "" then begin
        add i
          (Printf.sprintf "references.bib has %s where a field name belongs."
             (Text.quote (String.make 1 src.[i])))
          "Write each field as name = {value}, separated by commas.";
        (* Skip to the next comma or the end of the entry. *)
        let k = ref (i + 1) in
        while !k < n && src.[!k] <> ',' && src.[!k] <> close && src.[!k] <> '@' do
          incr k
        done;
        if !k < n && src.[!k] = '@' then (List.rev acc, !k, false) else fields !k close acc
      end
      else
        let j = skip_space j in
        if j >= n || src.[j] <> '=' then begin
          add i
            (Printf.sprintf "Field %s has no value." (Text.quote name))
            "Write it as name = {value}.";
          fields j close acc
        end
        else
          match value (j + 1) close with
          | Some (v, k) -> fields k close ((String.lowercase_ascii name, v, line_of i) :: acc)
          | None ->
              add i
                (Printf.sprintf "Field %s has no value lfm can read." (Text.quote name))
                "Put the value in braces: name = {value}.";
              let k = ref (j + 1) in
              while !k < n && src.[!k] <> ',' && src.[!k] <> '@' do
                incr k
              done;
              if !k < n && src.[!k] = '@' then (List.rev acc, !k, false) else fields !k close acc
  in
  let seen = Hashtbl.create 16 in
  let rec top i =
    match String.index_from_opt src i '@' with
    | None -> ()
    | Some at -> (
        let typ, j = word (at + 1) in
        let typ = String.lowercase_ascii typ in
        let j = skip_space j in
        if typ = "" || j >= n || (src.[j] <> '{' && src.[j] <> '(') then top (at + 1)
        else
          let close = if src.[j] = '{' then '}' else ')' in
          match typ with
          | "comment" | "preamble" -> (
              match if close = '}' then braced j else None with
              | Some (_, e) -> top e
              | None -> top (j + 1))
          | "string" ->
              let fs, e, _ = fields (j + 1) close [] in
              List.iter (fun (k, v, _) -> Hashtbl.replace macros k v) fs;
              top e
          | _ ->
              let k = skip_space (j + 1) in
              let key, e = word k in
              let e' = skip_space e in
              if key = "" || e' >= n || (src.[e'] <> ',' && src.[e'] <> close) then begin
                add at
                  (Printf.sprintf "The @%s entry has no key." typ)
                  "Start every entry with its key: @article{smith2020deep, …}.";
                top (j + 1)
              end
              else begin
                let fs, stop, closed = fields e' close [] in
                if not closed then
                  add at
                    (Printf.sprintf "Entry %s is not closed." (Text.quote key))
                    (Printf.sprintf "End the entry with %c." close);
                if Hashtbl.mem seen key then
                  add at
                    (Printf.sprintf "Key %s is used twice." (Text.quote key))
                    "Give each entry its own key; cite the same work under one key.";
                Hashtbl.replace seen key ();
                entries := { key; typ; fields = fs; line = line_of at } :: !entries;
                top (max stop (at + 1))
              end)
  in
  top 0;
  ( List.rev !entries,
    List.stable_sort (fun (a : problem) (b : problem) -> compare a.line b.line) (List.rev !problems)
  )

let field e name = List.find_map (fun (k, v, _) -> if k = name then Some v else None) e.fields

(* ── Values as text ── *)

let accents =
  [
    ( '"',
      [
        ('a', "ä");
        ('o', "ö");
        ('u', "ü");
        ('e', "ë");
        ('i', "ï");
        ('A', "Ä");
        ('O', "Ö");
        ('U', "Ü");
        ('y', "ÿ");
      ] );
    ( '\'',
      [
        ('a', "á");
        ('e', "é");
        ('i', "í");
        ('o', "ó");
        ('u', "ú");
        ('E', "É");
        ('c', "ć");
        ('n', "ń");
        ('s', "ś");
        ('z', "ź");
        ('y', "ý");
      ] );
    ('`', [ ('a', "à"); ('e', "è"); ('i', "ì"); ('o', "ò"); ('u', "ù") ]);
    ('^', [ ('a', "â"); ('e', "ê"); ('i', "î"); ('o', "ô"); ('u', "û") ]);
    ('~', [ ('a', "ã"); ('n', "ñ"); ('o', "õ"); ('N', "Ñ") ]);
    ('c', [ ('c', "ç"); ('C', "Ç"); ('s', "ş") ]);
    ( 'v',
      [
        ('c', "č");
        ('s', "š");
        ('z', "ž");
        ('r', "ř");
        ('e', "ě");
        ('C', "Č");
        ('S', "Š");
        ('Z', "Ž");
      ] );
    ('=', [ ('a', "ā"); ('e', "ē"); ('o', "ō"); ('u', "ū") ]);
    ('.', [ ('z', "ż"); ('Z', "Ż") ]);
  ]

let symbols =
  [
    ("ss", "ß");
    ("o", "ø");
    ("O", "Ø");
    ("ae", "æ");
    ("AE", "Æ");
    ("aa", "å");
    ("AA", "Å");
    ("l", "ł");
    ("L", "Ł");
    ("i", "ı");
  ]

let text v =
  let n = String.length v in
  let b = Buffer.create n in
  let i = ref 0 in
  while !i < n do
    let c = v.[!i] in
    if c = '{' || c = '}' then incr i
    else if c = '\\' && !i + 1 < n then begin
      let d = v.[!i + 1] in
      (* An accent command (an umlaut, a cedilla), a symbol command (sharp s), an escaped character. *)
      let next_letter k =
        let k = ref k in
        while !k < n && (v.[!k] = '{' || v.[!k] = ' ') do
          incr k
        done;
        if !k < n then Some (v.[!k], !k + 1) else None
      in
      match List.assoc_opt d accents with
      | Some table
        when (not (d = 'c' || d = 'v')) || (!i + 2 < n && (v.[!i + 2] = '{' || v.[!i + 2] = ' '))
        -> (
          match next_letter (!i + 2) with
          | Some (l, k) -> (
              match List.assoc_opt l table with
              | Some s ->
                  Buffer.add_string b s;
                  i := k
              | None ->
                  Buffer.add_char b l;
                  i := k)
          | None -> i := n)
      | _ ->
          if (d >= 'a' && d <= 'z') || (d >= 'A' && d <= 'Z') then begin
            let k = ref (!i + 1) in
            while
              !k < n && ((v.[!k] >= 'a' && v.[!k] <= 'z') || (v.[!k] >= 'A' && v.[!k] <= 'Z'))
            do
              incr k
            done;
            let cmd = String.sub v (!i + 1) (!k - !i - 1) in
            (match List.assoc_opt cmd symbols with
            | Some s -> Buffer.add_string b s
            | None -> (
                match cmd with
                | "textendash" -> Buffer.add_string b "–"
                | "textemdash" -> Buffer.add_string b "—"
                | _ -> ()));
            i := !k
          end
          else begin
            Buffer.add_char b d;
            i := !i + 2
          end
    end
    else if c = '~' then begin
      Buffer.add_char b ' ';
      incr i
    end
    else begin
      Buffer.add_char b c;
      incr i
    end
  done;
  String.concat " "
    (List.filter (( <> ) "")
       (String.split_on_char ' '
          (String.map (fun c -> if space c then ' ' else c) (Buffer.contents b))))

let get e name = match field e name with Some v -> text v | None -> ""
let title e = get e "title"

let year e =
  let digits s =
    let s = String.trim s in
    if String.length s >= 4 && String.for_all (fun c -> c >= '0' && c <= '9') (String.sub s 0 4)
    then int_of_string (String.sub s 0 4)
    else 0
  in
  match digits (get e "year") with 0 -> digits (get e "date") | y -> y

let strip_prefixes prefixes s =
  let low = String.lowercase_ascii s in
  match List.find_opt (fun p -> String.starts_with ~prefix:p low) prefixes with
  | Some p -> String.sub low (String.length p) (String.length low - String.length p)
  | None -> low

let doi e =
  String.trim
    (strip_prefixes
       [
         "https://doi.org/"; "http://doi.org/"; "https://dx.doi.org/"; "http://dx.doi.org/"; "doi:";
       ]
       (String.trim (get e "doi")))

let isbn e =
  match field e "isbn" with
  | Some v ->
      String.concat ""
        (List.filter_map
           (fun c ->
             if (c >= '0' && c <= '9') || c = 'X' || c = 'x' then Some (String.make 1 c) else None)
           (List.init (String.length v) (String.get v)))
  | None -> ""

let url e = match field e "url" with Some v -> String.trim (text v) | None -> ""

let arxiv e =
  let archive = String.lowercase_ascii (get e "archiveprefix" ^ get e "eprinttype") in
  if not (Text.contains archive "arxiv") then ""
  else
    let id = String.trim (strip_prefixes [ "arxiv:" ] (get e "eprint")) in
    (* Without its version: 2101.00001v2 is 2101.00001. *)
    match String.rindex_opt id 'v' with
    | Some k
      when k > 0
           && k + 1 < String.length id
           && String.for_all
                (fun c -> c >= '0' && c <= '9')
                (String.sub id (k + 1) (String.length id - k - 1))
           && id.[k - 1] >= '0'
           && id.[k - 1] <= '9' ->
        String.sub id 0 k
    | _ -> id

(* Split on " and " outside braces. *)
let split_names v =
  let n = String.length v in
  let out = ref [] and depth = ref 0 and from = ref 0 and i = ref 0 in
  while !i < n do
    (match v.[!i] with '{' -> incr depth | '}' -> depth := max 0 (!depth - 1) | _ -> ());
    if !depth = 0 && !i + 5 <= n && String.lowercase_ascii (String.sub v !i 5) = " and " then begin
      out := String.sub v !from (!i - !from) :: !out;
      i := !i + 5;
      from := !i
    end
    else incr i
  done;
  out := String.sub v !from (n - !from) :: !out;
  List.rev !out |> List.map String.trim |> List.filter (( <> ) "")

let name raw : Lock.author =
  let raw = String.trim raw in
  let n = String.length raw in
  if n >= 2 && raw.[0] = '{' && raw.[n - 1] = '}' then { family = text raw; given = "" }
  else
    (* A comma outside braces: Family, Given. *)
    let depth = ref 0 and comma = ref (-1) in
    String.iteri
      (fun i c ->
        match c with
        | '{' -> incr depth
        | '}' -> depth := max 0 (!depth - 1)
        | ',' when !depth = 0 && !comma < 0 -> comma := i
        | _ -> ())
      raw;
    if !comma >= 0 then
      {
        family = text (String.sub raw 0 !comma);
        given = text (String.sub raw (!comma + 1) (n - !comma - 1));
      }
    else
      let t = text raw in
      match String.rindex_opt t ' ' with
      | Some k ->
          { family = String.sub t (k + 1) (String.length t - k - 1); given = String.sub t 0 k }
      | None -> { family = t; given = "" }

let authors e =
  match field e "author" with
  | Some v -> List.map name (split_names v)
  | None -> ( match field e "editor" with Some v -> List.map name (split_names v) | None -> [])

(* Accented Latin letters as their base letter. *)
let folds =
  [
    ("äáàâãåāą", "a");
    ("ëéèêēěę", "e");
    ("ïíìîı", "i");
    ("öóòôõøō", "o");
    ("üúùûūů", "u");
    ("çćč", "c");
    ("ñń", "n");
    ("śšş", "s");
    ("źžż", "z");
    ("ýÿ", "y");
    ("ř", "r");
    ("ł", "l");
    ("ď", "d");
    ("ť", "t");
  ]

let fold_table =
  let h = Hashtbl.create 64 in
  List.iter
    (fun (chars, base) -> Array.iter (fun cp -> Hashtbl.replace h cp base) (Utf8.code_points chars))
    folds;
  Hashtbl.replace h 0xDF "ss";
  h

let fold s =
  let s = Utf8.lowercase s in
  let b = Buffer.create (String.length s) in
  let pending_space = ref false in
  let put str =
    if !pending_space && Buffer.length b > 0 then Buffer.add_char b ' ';
    pending_space := false;
    Buffer.add_string b str
  in
  let n = String.length s in
  let i = ref 0 in
  while !i < n do
    let cp, len = Utf8.decode s !i in
    (if (cp >= Char.code 'a' && cp <= Char.code 'z') || (cp >= Char.code '0' && cp <= Char.code '9')
     then put (String.make 1 (Char.chr cp))
     else
       match Hashtbl.find_opt fold_table cp with
       | Some base -> put base
       | None ->
           if cp >= 0x80 && Utf8.word cp then put (String.sub s !i len) else pending_space := true);
    i := !i + len
  done;
  Buffer.contents b

(* ── Required fields ── *)

let required =
  [
    ("article", [ [ "author" ]; [ "title" ]; [ "journal"; "journaltitle" ]; [ "year"; "date" ] ]);
    ("book", [ [ "author"; "editor" ]; [ "title" ]; [ "publisher" ]; [ "year"; "date" ] ]);
    ("inbook", [ [ "author"; "editor" ]; [ "title" ]; [ "publisher" ]; [ "year"; "date" ] ]);
    ( "incollection",
      [ [ "author" ]; [ "title" ]; [ "booktitle" ]; [ "publisher" ]; [ "year"; "date" ] ] );
    ("inproceedings", [ [ "author" ]; [ "title" ]; [ "booktitle" ]; [ "year"; "date" ] ]);
    ("conference", [ [ "author" ]; [ "title" ]; [ "booktitle" ]; [ "year"; "date" ] ]);
    ("phdthesis", [ [ "author" ]; [ "title" ]; [ "school"; "institution" ]; [ "year"; "date" ] ]);
    ("mastersthesis", [ [ "author" ]; [ "title" ]; [ "school"; "institution" ]; [ "year"; "date" ] ]);
    ("thesis", [ [ "author" ]; [ "title" ]; [ "school"; "institution" ]; [ "year"; "date" ] ]);
    ("techreport", [ [ "author" ]; [ "title" ]; [ "institution" ]; [ "year"; "date" ] ]);
    ("report", [ [ "author" ]; [ "title" ]; [ "institution" ]; [ "year"; "date" ] ]);
    ("online", [ [ "title" ]; [ "url"; "doi"; "eprint" ]; [ "year"; "date" ] ]);
    ("misc", [ [ "title" ]; [ "year"; "date" ] ]);
    ("unpublished", [ [ "author" ]; [ "title" ]; [ "year"; "date" ] ]);
    ("dataset", [ [ "title" ]; [ "year"; "date" ] ]);
    ("software", [ [ "title" ]; [ "year"; "date" ] ]);
  ]

let missing e =
  let has k = match field e k with Some v -> String.trim (text v) <> "" | None -> false in
  let needs =
    match List.assoc_opt e.typ required with
    | Some r -> r
    | None -> [ [ "title" ]; [ "year"; "date" ] ]
  in
  List.filter_map
    (fun alts -> if List.exists has alts then None else Some (String.concat " or " alts))
    needs

(* ── The checks ── *)

type finding = { file : string; line : int; message : string; fix : string }

let check ~(paper : P.t) ~paper_file ~bib ~bib_file ~lock =
  let out = ref [] in
  let add file line message fix = out := { file; line; message; fix } :: !out in
  let by_key = Hashtbl.create 32 in
  List.iter (fun e -> if not (Hashtbl.mem by_key e.key) then Hashtbl.replace by_key e.key e) bib;
  let cited = Hashtbl.create 32 in
  P.iter_inlines
    (function
      | P.Cite { items; line; _ } ->
          List.iter
            (fun (c : P.cite) ->
              if not (Hashtbl.mem by_key c.key) then
                add paper_file line
                  (Printf.sprintf "Citation @%s names no entry in references.bib." c.key)
                  (Printf.sprintf
                     "Run lfm paper cite <DOI, arXiv id, ISBN or address> for the work and cite \
                      the key it prints; a work lfm cannot fetch cannot be cited.")
              else if not (Hashtbl.mem cited c.key) then Hashtbl.replace cited c.key line)
            items
      | _ -> ())
    paper.blocks;
  List.iter
    (fun e ->
      if not (Hashtbl.mem cited e.key) then
        add bib_file e.line
          (Printf.sprintf "Entry %s is never cited." (Text.quote e.key))
          (Printf.sprintf "Cite it as [@%s] where the paper relies on it, or delete the entry."
             e.key)
      else
        begin match
          Lock.find lock ~url:(url e) ~isbn:(isbn e) ~key:e.key ~doi:(doi e) ~arxiv:(arxiv e)
        with
        | None ->
            add bib_file e.line
              (Printf.sprintf "Entry %s has no verified record in references.lock."
                 (Text.quote e.key))
              "Write it with lfm paper cite <DOI, arXiv id, ISBN or address>, which fetches the \
               work's record; entries typed by hand are not verified."
        | Some r ->
            let first = match authors e with a :: _ -> fold a.family | [] -> "" in
            let r_first = match r.authors with a :: _ -> fold a.family | [] -> "" in
            let t = fold (title e) and rt = fold r.title in
            let title_ok =
              t = rt
              || (String.length t >= 20 && String.starts_with ~prefix:t rt)
              || (String.length rt >= 20 && String.starts_with ~prefix:rt t)
            in
            if not title_ok then
              add bib_file e.line
                (Printf.sprintf "Entry %s's title %s is not the work's title %s." (Text.quote e.key)
                   (Text.quote (title e))
                   (Text.quote r.title))
                "Cite the work the record describes: run lfm paper cite again for the work you \
                 mean.";
            (* A web document's or a book's record verifies its title and year. *)
            let registry = not (List.mem r.source [ "web"; "openlibrary" ]) in
            if registry && first <> r_first then
              add bib_file e.line
                (Printf.sprintf "Entry %s's first author is not %s, as the record says."
                   (Text.quote e.key)
                   (Text.quote (match r.authors with a :: _ -> a.family | [] -> "nobody")))
                "Keep the authors as lfm paper cite wrote them, in their order.";
            if year e <> r.year then
              add bib_file e.line
                (Printf.sprintf "Entry %s's year %d is not the record's %d." (Text.quote e.key)
                   (year e) r.year)
                "Keep the year lfm paper cite wrote.";
            if r.retracted then
              add bib_file e.line
                (Printf.sprintf "Entry %s was retracted." (Text.quote e.key))
                "Do not rest the paper on a retracted work: cite another source for the claim, or \
                 discuss the retraction itself."
        end;
      match missing e with
      | [] -> ()
      | fs ->
          add bib_file e.line
            (Printf.sprintf "Entry %s (@%s) lacks %s." (Text.quote e.key) e.typ
               (String.concat ", " fs))
            "Fill the fields from the work's record; lfm paper cite writes them all.")
    bib;
  let rank f = ((if f.file = paper_file then 0 else 1), f.line) in
  List.stable_sort (fun a b -> compare (rank a) (rank b)) (List.rev !out)

(* ── Tests ── *)

let%fixture bibtex =
  {|% A comment line
@string{nat = "Nature"}
@article{smith2020deep,
  author = {Smith, Ann and Ng, {Bo} and {World Health Organization}},
  title = {Deep {L}earning of \"Uber-Things \& More},
  journal = nat # { Physics},
  year = 2020,
  doi = {https://doi.org/10.1000/XYZ},
}

@misc{vaswani2017attention,
  title = "Attention Is All You Need",
  author = "Ashish Vaswani and Noam Shazeer",
  year = {2017}, eprint = {1706.03762v7}, archivePrefix = {arXiv},
}
@comment{ ignored @article{x, } }
@book{nobody2001,
  title = {A Book},
}
|}

let%test "entries read with keys, types, fields, macros, lines; values as text" =
  match parse bibtex with
  | [ a; b; c ], [] ->
      a.key = "smith2020deep" && a.typ = "article" && a.line = 3
      && title a = "Deep Learning of Über-Things & More"
      && get a "journal" = "Nature Physics"
      && year a = 2020
      && doi a = "10.1000/xyz"
      && List.map (fun (x : Lock.author) -> x.family) (authors a)
         = [ "Smith"; "Ng"; "World Health Organization" ]
      && b.key = "vaswani2017attention" && b.line = 11
      && arxiv b = "1706.03762"
      && (List.hd (authors b)).family = "Vaswani"
      && c.key = "nobody2001"
      && missing c = [ "author or editor"; "publisher"; "year or date" ]
      && missing a = []
  | _ -> false

let%test "broken entries are reported at their lines and the rest still reads" =
  let es, ps =
    parse
      "@article{,\n\
      \ title={x}}\n\
       @article{a,\n\
      \ title = ,\n\
      \ year={1}}\n\
       @article{a, title={y}}\n\
       @book{open,\n\
      \ title={z}"
  in
  List.map (fun e -> e.key) es = [ "a"; "a"; "open" ]
  && List.map (fun (p : problem) -> p.line) ps = [ 1; 4; 6; 7 ]

let%test "fold compares titles and names across case, accents and punctuation" =
  fold "Über-Things: A {Study}!" = "uber things a study"
  && fold "Müller" = fold "Muller"
  && fold "Gödel, Escher" = "godel escher"

let%fixture paper_md =
  "---\n\
   title: T\n\
   ---\n\n\
   # Intro\n\n\
   As [@smith2020deep; @ghost] showed, @vaswani2017attention holds.\n"

let%fixture record key title family year : Lock.record =
  {
    key;
    source = "crossref";
    doi = "";
    arxiv = "";
    title;
    authors = [ { family; given = "" } ];
    year;
    container = "";
    typ = "article";
    retracted = false;
    fetched = "2026-12-13";
    url = "";
    isbn = "";
    sha256 = "";
    supplied = [];
  }

let%test
    "the reference checks: unknown citations, uncited entries, missing and wrong records, \
     retractions, missing fields" =
  let paper = P.read ~lang:"en" paper_md in
  let bib, _ = parse bibtex in
  let lock =
    [
      record "smith2020deep" "Deep learning of über-things & more" "Smith" 2020;
      {
        (record "vaswani2017attention" "Attention is all you need" "Vaswani" 2018) with
        retracted = true;
      };
    ]
  in
  let fs = check ~paper ~paper_file:"paper.md" ~bib ~bib_file:"references.bib" ~lock in
  List.map (fun f -> (f.file, f.line, f.message)) fs
  = [
      ("paper.md", 7, "Citation @ghost names no entry in references.bib.");
      ("references.bib", 11, "Entry \"vaswani2017attention\"'s year 2017 is not the record's 2018.");
      ("references.bib", 11, "Entry \"vaswani2017attention\" was retracted.");
      ("references.bib", 17, "Entry \"nobody2001\" is never cited.");
      ( "references.bib",
        17,
        "Entry \"nobody2001\" (@book) lacks author or editor, publisher, year or date." );
    ]

let%test "a verified, cited, complete entry is quiet; an entry without a record is not" =
  let paper = P.read ~lang:"en" "Text [@a].\n" in
  let bib, _ = parse "@article{a, author={Ng, Bo}, title={On X}, journal={J}, year={2001}}" in
  let ok lock = check ~paper ~paper_file:"p" ~bib ~bib_file:"b" ~lock in
  ok [ record "a" "On x." "Ng" 2001 ] = []
  && List.map (fun f -> f.message) (ok [])
     = [ "Entry \"a\" has no verified record in references.lock." ]

let%prop "the BibTeX reader never raises and every line is in the file [budget 300ms: 400 texts]" =
  let pieces =
    [|
      "@article{";
      "@string{";
      "@comment{";
      "@book(";
      "key,";
      "title";
      " = ";
      "{";
      "}";
      "\"";
      ",";
      "#";
      "\n";
      "and";
      "\\\"";
      "\\";
      "@";
      ")";
      "year = 2020";
      "{\\c c}";
      "\xc3\xa9";
      "\xff";
    |]
  in
  let gen =
    let open Fennec_hunt_prop.Gen in
    map (String.concat "")
      (list_size (int_range 0 50)
         (oneof
            [
              map (fun i -> pieces.(i)) (int_range 0 (Array.length pieces - 1));
              string_size (int_range 0 6);
            ]))
  in
  Fennec_hunt_prop.forall ~count:400 ~print:String.escaped gen (fun s ->
      let lines = List.length (String.split_on_char '\n' s) in
      let es, ps = parse s in
      List.for_all
        (fun (e : entry) ->
          e.line >= 1 && e.line <= lines
          && List.for_all
               (fun (_, v, l) ->
                 ignore (text v);
                 l >= 1 && l <= lines)
               e.fields
          &&
          (ignore (authors e, missing e, year e, doi e, arxiv e, fold (title e));
           true))
        es
      && List.for_all (fun (p : problem) -> p.line >= 1 && p.line <= lines) ps)
