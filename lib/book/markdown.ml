open Lfm_base

type t = {
  title : string;
  body : string;
  images : string list;
  links : string list;
  ids : string list;
}

let escape s =
  let b = Buffer.create (String.length s + 8) in
  String.iter
    (function
      | '&' -> Buffer.add_string b "&amp;"
      | '<' -> Buffer.add_string b "&lt;"
      | '>' -> Buffer.add_string b "&gt;"
      | '"' -> Buffer.add_string b "&quot;"
      | c -> Buffer.add_char b c)
    s;
  Buffer.contents b

(* The language's quotation marks: double open and close, single open and close. *)
let quotes = function
  | "de" -> ("\xe2\x80\x9e", "\xe2\x80\x9c", "\xe2\x80\x9a", "\xe2\x80\x98")
  | "fr" -> ("\xc2\xab\xc2\xa0", "\xc2\xa0\xc2\xbb", "\xe2\x80\xb9\xc2\xa0", "\xc2\xa0\xe2\x80\xba")
  | "pl" -> ("\xe2\x80\x9e", "\xe2\x80\x9d", "\xe2\x80\x9a", "\xe2\x80\x99")
  | _ -> ("\xe2\x80\x9c", "\xe2\x80\x9d", "\xe2\x80\x98", "\xe2\x80\x99")

let word_byte c =
  match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' -> true | c -> Char.code c >= 0x80

(* Straight quotes, dashes and ellipses as the language writes them. A quote opens at the start or
   after a space or an opening bracket, else it closes; an apostrophe between letters stays one. *)
let typeset ~lang s =
  let dq_open, dq_close, sq_open, sq_close = quotes lang in
  let b = Buffer.create (String.length s + 16) in
  let n = String.length s in
  let opens i =
    i = 0 || match s.[i - 1] with ' ' | '\t' | '\n' | '(' | '[' -> true | _ -> false
  in
  let rec go i =
    if i < n then
      match s.[i] with
      | '"' ->
          Buffer.add_string b (if opens i then dq_open else dq_close);
          go (i + 1)
      | '\'' when i > 0 && i + 1 < n && word_byte s.[i - 1] && word_byte s.[i + 1] ->
          Buffer.add_string b "\xe2\x80\x99";
          go (i + 1)
      | '\'' ->
          Buffer.add_string b (if opens i then sq_open else sq_close);
          go (i + 1)
      | '-' when i + 2 < n && s.[i + 1] = '-' && s.[i + 2] = '-' ->
          Buffer.add_string b "\xe2\x80\x94";
          go (i + 3)
      | '-' when i + 1 < n && s.[i + 1] = '-' ->
          Buffer.add_string b "\xe2\x80\x93";
          go (i + 2)
      | '.' when i + 2 < n && s.[i + 1] = '.' && s.[i + 2] = '.' ->
          Buffer.add_string b "\xe2\x80\xa6";
          go (i + 3)
      | c ->
          Buffer.add_char b c;
          go (i + 1)
  in
  go 0;
  Buffer.contents b

type acc = {
  mutable images : string list;
  mutable links : string list;
  mutable notes : string list;
}

(* Inline Markdown to XHTML. *)
(* A note's number: its place among the notes referred to so far, from 1. *)
let note_number acc id =
  let rec go i = function [] -> 0 | x :: r -> if x = id then i else go (i + 1) r in
  go 1 (List.rev acc.notes)

let rec inline ~lang acc s =
  let b = Buffer.create (String.length s * 2) in
  let n = String.length s in
  let text t = Buffer.add_string b (escape (typeset ~lang t)) in
  let index c i = String.index_from_opt s i c in
  (* [label](target) at i: the label, the target and the index after it. *)
  let bracket i =
    match index ']' (i + 1) with
    | Some j when j + 1 < n && s.[j + 1] = '(' ->
        Option.map
          (fun k ->
            (String.sub s (i + 1) (j - i - 1), String.trim (String.sub s (j + 2) (k - j - 2)), k + 1))
          (index ')' (j + 2))
    | _ -> None
  in
  let rec go i run =
    let flush () = if run < i then text (String.sub s run (i - run)) in
    if i >= n then flush ()
    else
      match s.[i] with
      | '\\' when i + 1 < n ->
          flush ();
          Buffer.add_string b (escape (String.make 1 s.[i + 1]));
          go (i + 2) (i + 2)
      | '`' -> (
          match index '`' (i + 1) with
          | Some j ->
              flush ();
              Printf.bprintf b "<code>%s</code>" (escape (String.sub s (i + 1) (j - i - 1)));
              go (j + 1) (j + 1)
          | None -> go (i + 1) run)
      | '!' when i + 1 < n && s.[i + 1] = '[' -> (
          match bracket (i + 1) with
          | Some (alt, src, e) ->
              flush ();
              acc.images <- src :: acc.images;
              Printf.bprintf b "<img src=\"%s\" alt=\"%s\"/>" (escape src) (escape alt);
              go e e
          | None -> go (i + 1) run)
      | '[' when i + 1 < n && s.[i + 1] = '^' -> (
          match index ']' i with
          | Some j ->
              flush ();
              let id = String.sub s (i + 2) (j - i - 2) in
              (* Numbered by first reference, whatever the label; the first carries the id the
                 note links back to. *)
              let first = not (List.mem id acc.notes) in
              if first then acc.notes <- id :: acc.notes;
              Printf.bprintf b "<sup><a epub:type=\"noteref\" href=\"#fn-%s\"%s>%d</a></sup>"
                (escape id)
                (if first then Printf.sprintf " id=\"fnref-%s\"" (escape id) else "")
                (note_number acc id);
              go (j + 1) (j + 1)
          | None -> go (i + 1) run)
      | '[' -> (
          match bracket i with
          | Some (label, href, e) ->
              flush ();
              acc.links <- href :: acc.links;
              Printf.bprintf b "<a href=\"%s\">%s</a>" (escape href) (inline ~lang acc label);
              go e e
          | None -> go (i + 1) run)
      | ('*' | '_') as c -> (
          let strong = i + 1 < n && s.[i + 1] = c in
          let mark = if strong then String.make 2 c else String.make 1 c in
          let start = i + String.length mark in
          (* An underscore inside a word is a letter, as in snake_case. *)
          let free = c = '*' || i = 0 || not (word_byte s.[i - 1]) in
          match Text.find ~from:start s mark with
          | Some j when free && j > start && s.[start] <> ' ' ->
              flush ();
              let tag = if strong then "strong" else "em" in
              Printf.bprintf b "<%s>%s</%s>" tag
                (inline ~lang acc (String.sub s start (j - start)))
                tag;
              let e = j + String.length mark in
              go e e
          | _ -> go (i + 1) run)
      | _ -> go (i + 1) run
  in
  go 0 0;
  Buffer.contents b

(* ── Blocks ── *)

let scene_break l =
  let t = String.concat "" (String.split_on_char ' ' (String.trim l)) in
  String.length t >= 3 && (String.for_all (( = ) '*') t || String.for_all (( = ) '-') t)

let list_item l =
  let t = String.trim l in
  if String.starts_with ~prefix:"- " t || String.starts_with ~prefix:"* " t then
    Some (`Ul, String.sub t 2 (String.length t - 2))
  else
    match String.index_opt t '.' with
    | Some k
      when k > 0
           && k + 1 < String.length t
           && t.[k + 1] = ' '
           && String.for_all (fun c -> c >= '0' && c <= '9') (String.sub t 0 k) ->
        Some (`Ol, String.sub t (k + 2) (String.length t - k - 2))
    | _ -> None

let heading l =
  let t = String.trim l in
  let k = ref 0 in
  while !k < String.length t && t.[!k] = '#' do
    incr k
  done;
  if !k >= 1 && !k <= 6 && !k < String.length t && t.[!k] = ' ' then
    Some (!k, String.trim (String.sub t !k (String.length t - !k)))
  else None

(* Lines without HTML comments, which may span lines. *)
let uncommented source =
  let b = Buffer.create (String.length source) in
  let n = String.length source in
  let rec go i =
    if i < n then
      match Text.find ~from:i source "<!--" with
      | Some j -> (
          Buffer.add_string b (String.sub source i (j - i));
          match Text.find ~from:(j + 4) source "-->" with Some k -> go (k + 3) | None -> ())
      | None -> Buffer.add_string b (String.sub source i (n - i))
  in
  go 0;
  String.split_on_char '\n' (Buffer.contents b)

(* A heading's text without its emphasis marks. *)
let plain s =
  String.concat ""
    (List.filter_map
       (fun c -> if c = '*' || c = '_' || c = '`' then None else Some (String.make 1 c))
       (List.init (String.length s) (String.get s)))

let render ~lang source =
  let acc = { images = []; links = []; notes = [] } in
  let b = Buffer.create (String.length source * 2) in
  let title = ref "" and ids = ref [] and notes_def = ref [] in
  let para = ref [] in
  let close_para () =
    match List.rev !para with
    | [] -> ()
    | ls ->
        para := [];
        let t = String.concat " " (List.map String.trim ls) in
        (* An image alone is a figure. *)
        if
          String.starts_with ~prefix:"![" t && String.ends_with ~suffix:")" t
          && not (String.contains (String.sub t 2 (String.length t - 2)) '!')
        then Printf.bprintf b "<figure>%s</figure>\n" (inline ~lang acc t)
        else Printf.bprintf b "<p>%s</p>\n" (inline ~lang acc t)
  in
  let rec blocks = function
    | [] -> close_para ()
    | l :: rest when String.trim l = "" ->
        close_para ();
        blocks rest
    | l :: rest when heading l <> None ->
        close_para ();
        let k, t = Option.get (heading l) in
        if k = 1 && !title = "" then title := plain t
        else Printf.bprintf b "<h%d>%s</h%d>\n" (min 6 (k + 1)) (inline ~lang acc t) (min 6 (k + 1));
        blocks rest
    | l :: rest when scene_break l ->
        close_para ();
        Buffer.add_string b "<hr class=\"scene\"/>\n";
        blocks rest
    | l :: rest when String.starts_with ~prefix:"[^" (String.trim l) && Text.contains l "]:" ->
        close_para ();
        let t = String.trim l in
        let j = String.index t ']' in
        let id = String.sub t 2 (j - 2) in
        notes_def :=
          (id, String.trim (String.sub t (j + 2) (String.length t - j - 2))) :: !notes_def;
        blocks rest
    | l :: _ as ls when String.starts_with ~prefix:">" (String.trim l) ->
        close_para ();
        let quoted, rest = take (fun l -> String.starts_with ~prefix:">" (String.trim l)) ls in
        let inner =
          List.map
            (fun l ->
              let t = String.trim l in
              String.trim (String.sub t 1 (String.length t - 1)))
            quoted
        in
        Printf.bprintf b "<blockquote><p>%s</p></blockquote>\n"
          (inline ~lang acc (String.concat " " inner));
        blocks rest
    | l :: _ as ls when list_item l <> None ->
        close_para ();
        let kind = fst (Option.get (list_item l)) in
        let items, rest =
          take (fun l -> match list_item l with Some (k, _) -> k = kind | None -> false) ls
        in
        let tag = match kind with `Ul -> "ul" | `Ol -> "ol" in
        Printf.bprintf b "<%s>\n" tag;
        List.iter
          (fun l ->
            Printf.bprintf b "<li>%s</li>\n" (inline ~lang acc (snd (Option.get (list_item l)))))
          items;
        Printf.bprintf b "</%s>\n" tag;
        blocks rest
    | l :: rest ->
        para := l :: !para;
        blocks rest
  and take p = function
    | l :: rest when p l ->
        let a, r = take p rest in
        (l :: a, r)
    | ls -> ([], ls)
  in
  blocks (uncommented source);
  (* The notes in the order they are first referred to, each led by its number, linked back. *)
  let referred = List.rev acc.notes in
  let rank (id, _) =
    let rec go i = function [] -> max_int | x :: r -> if x = id then i else go (i + 1) r in
    go 0 referred
  in
  (match List.stable_sort (fun a b -> compare (rank a) (rank b)) (List.rev !notes_def) with
  | [] -> ()
  | ns ->
      Buffer.add_string b "<section epub:type=\"footnotes\" class=\"footnotes\">\n";
      List.iter
        (fun (id, t) ->
          ids := ("fn-" ^ id) :: !ids;
          let mark =
            if List.mem id referred then
              Printf.sprintf "<a href=\"#fnref-%s\">%d</a>. " (escape id) (note_number acc id)
            else ""
          in
          Printf.bprintf b "<aside epub:type=\"footnote\" id=\"fn-%s\"><p>%s%s</p></aside>\n"
            (escape id) mark (inline ~lang acc t))
        ns;
      Buffer.add_string b "</section>\n");
  ids := List.map (fun n -> "fnref-" ^ n) acc.notes @ !ids;
  {
    title = !title;
    body = Buffer.contents b;
    images = List.rev acc.images;
    links = List.rev acc.links;
    ids = !ids;
  }

(* ── Tests ── *)

let%test "typography by language: German quotes, dashes, ellipses, apostrophes" =
  typeset ~lang:"de" "Sie sagte \"Ja\" -- und ging... Das ist's."
  = "Sie sagte \xe2\x80\x9eJa\xe2\x80\x9c \xe2\x80\x93 und ging\xe2\x80\xa6 Das ist\xe2\x80\x99s."
  && typeset ~lang:"en" "\"Yes\" --- 'no'"
     = "\xe2\x80\x9cYes\xe2\x80\x9d \xe2\x80\x94 \xe2\x80\x98no\xe2\x80\x99"

let%test "blocks: title, paragraphs, a scene break, a quotation, a list, a figure, footnotes" =
  let t =
    render ~lang:"en"
      "# The *Title*\n\n\
       First line\n\
       same paragraph.\n\n\
       ***\n\n\
       > A quote\n\
       > goes on.\n\n\
       - one\n\
       - two\n\n\
       ![A map](../images/map.png)\n\n\
       A note[^1] and a [link](02.md).\n\n\
       [^1]: The note.\n\
       <!-- hidden\n\
      \   comment -->"
  in
  t.title = "The Title"
  && Text.contains t.body "<p>First line same paragraph.</p>"
  && Text.contains t.body "<hr class=\"scene\"/>"
  && Text.contains t.body "<blockquote><p>A quote goes on.</p></blockquote>"
  && Text.contains t.body "<ul>\n<li>one</li>\n<li>two</li>\n</ul>"
  && Text.contains t.body "<figure><img src=\"../images/map.png\" alt=\"A map\"/></figure>"
  && Text.contains t.body "href=\"#fn-1\""
  && Text.contains t.body "id=\"fn-1\""
  && (not (Text.contains t.body "hidden"))
  && t.images = [ "../images/map.png" ]
  && t.links = [ "02.md" ]

let%test "inline: emphasis, strong, code, escapes; an underscore inside a word stays" =
  let t = render ~lang:"en" "# T\n\n*a* **b** _c_ `x<y` snake_case_name \\*not\\* & <b>" in
  Text.contains t.body
    "<em>a</em> <strong>b</strong> <em>c</em> <code>x&lt;y</code> snake_case_name *not* &amp; \
     &lt;b&gt;"

let%test "footnotes are numbered by first reference, whatever their labels, and lead their notes" =
  let t =
    render ~lang:"en" "# T\n\nOne[^b] and two[^a], one again[^b].\n\n[^a]: Note a.\n[^b]: Note b.\n"
  in
  let at s = Option.value (Text.find t.body s) ~default:(-1) in
  Text.contains t.body "href=\"#fn-b\" id=\"fnref-b\">1</a>"
  && Text.contains t.body "href=\"#fn-a\" id=\"fnref-a\">2</a>"
  && Text.contains t.body "href=\"#fn-b\">1</a>"
  && at "<a href=\"#fnref-b\">1</a>. Note b." < at "<a href=\"#fnref-a\">2</a>. Note a."
  && at "<a href=\"#fnref-b\">1</a>. Note b." > 0

(* Whether XHTML is well formed as far as the reader cares: every element closed in order, no
   stray angle bracket, every ampersand a reference. *)
let%fixture well_formed x =
  let n = String.length x in
  let rec go i stack =
    if i >= n then stack = []
    else
      match x.[i] with
      | '<' -> (
          match String.index_from_opt x i '>' with
          | None -> false
          | Some e ->
              let tag = String.sub x (i + 1) (e - i - 1) in
              let name t =
                match String.index_opt t ' ' with Some k -> String.sub t 0 k | None -> t
              in
              if tag = "" || String.contains tag '<' then false
              else if tag.[0] = '/' then
                match stack with
                | top :: rest when top = String.sub tag 1 (String.length tag - 1) -> go (e + 1) rest
                | _ -> false
              else if tag.[String.length tag - 1] = '/' then go (e + 1) stack
              else go (e + 1) (name tag :: stack))
      | '>' -> false
      | '&' -> List.exists (Text.at x i) [ "&amp;"; "&lt;"; "&gt;"; "&quot;" ] && go (i + 1) stack
      | _ -> go (i + 1) stack
  in
  go 0 []

let%prop
    "any text renders to well-formed XHTML in any language [budget 200ms: 300 generated texts, \
     three languages]" =
  let pieces =
    [
      "# ";
      "## ";
      "> ";
      "- ";
      "1. ";
      "***";
      "* * *";
      "---";
      "*";
      "**";
      "_";
      "`";
      "\\";
      "[";
      "]";
      "](";
      ")";
      "![a";
      "[^1]";
      "[^1]: ";
      "<!--";
      "-->";
      "<b>";
      "&";
      "\"";
      "'";
      "--";
      "...";
      "\n";
      "\n\n";
      "word";
      " ";
      "\xc3\xa9";
      "\xe2\x80";
    ]
  in
  let gen =
    QCheck2.Gen.(
      map (String.concat "")
        (list_size (int_range 0 60) (oneof [ oneof_list pieces; string_small ])))
  in
  Fennec_hunt_prop.forall ~count:300 gen (fun s ->
      List.for_all
        (fun lang ->
          let t = render ~lang s in
          well_formed t.body && not (String.contains t.title '\n'))
        [ "en"; "de"; "fr" ])
