(* Text files read as the blocks a page would show (section 13): what the copy rules check in a .txt or
   .md file, each block with the line it starts on. Markdown is read as far as prose needs: front
   matter, code, quotations, tables, link definitions and HTML comments are not the author's copy and
   are left out, as on a page; headings and list items are blocks of their own; links keep their text
   and images go. *)

type block = { text : string; line : int }

let blank l = String.trim l = ""

(* Blocks between blank lines, hard-wrapped lines joined. *)
let of_text s =
  let lines = String.split_on_char '\n' s in
  let out = ref [] and cur = ref [] and start = ref 0 in
  let flush () =
    if !cur <> [] then
      out := { text = String.concat " " (List.rev_map String.trim !cur); line = !start } :: !out;
    cur := []
  in
  List.iteri
    (fun i l ->
      let l = if String.ends_with ~suffix:"\r" l then String.sub l 0 (String.length l - 1) else l in
      if blank l then flush ()
      else begin
        if !cur = [] then start := i + 1;
        cur := l :: !cur
      end)
    lines;
  flush ();
  List.rev !out

(* ── Markdown ── *)

let indent l =
  let n = String.length l in
  let rec go i = if i < n && l.[i] = ' ' then go (i + 1) else i in
  go 0

let fence l =
  let t = String.trim l in
  String.starts_with ~prefix:"```" t || String.starts_with ~prefix:"~~~" t

let heading l =
  let t = String.trim l in
  let n = String.length t in
  let rec hashes i = if i < n && t.[i] = '#' then hashes (i + 1) else i in
  let h = hashes 0 in
  if h >= 1 && h <= 6 && (h = n || t.[h] = ' ') then Some (String.trim (String.sub t h (n - h)))
  else None

(* A list item's marker and the text after it. *)
let item l =
  let t = String.trim l in
  let n = String.length t in
  if n >= 2 && (t.[0] = '-' || t.[0] = '*' || t.[0] = '+') && t.[1] = ' ' then
    Some (String.sub t 2 (n - 2))
  else
    let rec digits i = if i < n && t.[i] >= '0' && t.[i] <= '9' then digits (i + 1) else i in
    let d = digits 0 in
    if d > 0 && d + 1 < n && (t.[d] = '.' || t.[d] = ')') && t.[d + 1] = ' ' then
      Some (String.sub t (d + 2) (n - d - 2))
    else None

let rule_line l =
  let t = String.trim l in
  (String.length t >= 3 && String.for_all (fun c -> c = '-' || c = ' ') t)
  || (String.length t >= 3 && String.for_all (fun c -> c = '*' || c = ' ') t)
  || (String.length t >= 3 && String.for_all (fun c -> c = '_' || c = ' ') t)

let setext l =
  let t = String.trim l in
  t <> "" && (String.for_all (( = ) '=') t || String.for_all (( = ) '-') t)

let table l =
  let t = String.trim l in
  String.length t > 1 && t.[0] = '|'

let quote l = String.starts_with ~prefix:">" (String.trim l)

let definition l =
  let t = String.trim l in
  String.length t > 3
  && t.[0] = '['
  &&
  match String.index_opt t ']' with
  | Some k -> k + 1 < String.length t && t.[k + 1] = ':'
  | None -> false

(* Inline marks: links keep their text, images, code spans, autolinks and HTML tags go, emphasis
   marks go and their words stay. *)
let inline s =
  let n = String.length s in
  let b = Buffer.create n in
  let close_paren i = match String.index_from_opt s i ')' with Some j -> j | None -> n - 1 in
  let rec go i =
    if i >= n then ()
    else
      match s.[i] with
      | '`' -> (
          (* A code span, however many backticks open it. *)
          let rec ticks j = if j < n && s.[j] = '`' then ticks (j + 1) else j in
          let k = ticks i in
          let run = String.sub s i (k - i) in
          match Lfm_base.Text.find ~from:k s run with
          | Some e -> go (e + String.length run)
          | None -> go k)
      | '!' when i + 1 < n && s.[i + 1] = '[' -> (
          match String.index_from_opt s i ']' with
          | Some e when e + 1 < n && s.[e + 1] = '(' -> go (close_paren e + 1)
          | _ ->
              Buffer.add_char b '!';
              go (i + 1))
      | '[' -> (
          match String.index_from_opt s i ']' with
          | Some e ->
              Buffer.add_string b (String.sub s (i + 1) (e - i - 1));
              if e + 1 < n && s.[e + 1] = '(' then go (close_paren e + 1)
              else if e + 1 < n && s.[e + 1] = '[' then
                go
                  (match String.index_from_opt s (e + 1) ']' with Some r -> r + 1 | None -> e + 1)
              else go (e + 1)
          | None ->
              Buffer.add_char b '[';
              go (i + 1))
      | '<' -> (
          match String.index_from_opt s i '>' with
          | Some e
            when e > i + 1
                 && (s.[i + 1] = '/'
                    || s.[i + 1] = '!'
                    || Char.lowercase_ascii s.[i + 1] >= 'a'
                       && Char.lowercase_ascii s.[i + 1] <= 'z') ->
              go (e + 1)
          | _ ->
              Buffer.add_char b '<';
              go (i + 1))
      | '*' -> go (i + 1)
      (* Emphasis at a word's edge; inside a word ("snake_case", "café_crème") it stays. *)
      | '_'
        when i = 0
             || (not (Lfm_base.Utf8.word (fst (Lfm_base.Utf8.decode s (Lfm_base.Utf8.prev s i)))))
             || i + 1 >= n
             || not (Lfm_base.Utf8.word (fst (Lfm_base.Utf8.decode s (i + 1)))) ->
          go (i + 1)
      | '\\' when i + 1 < n ->
          Buffer.add_char b s.[i + 1];
          go (i + 2)
      | c ->
          Buffer.add_char b c;
          go (i + 1)
  in
  go 0;
  String.concat " " (List.filter (( <> ) "") (String.split_on_char ' ' (Buffer.contents b)))

let of_markdown s =
  let lines = Array.of_list (String.split_on_char '\n' s) in
  let lines =
    Array.map
      (fun l -> if String.ends_with ~suffix:"\r" l then String.sub l 0 (String.length l - 1) else l)
      lines
  in
  let n = Array.length lines in
  let out = ref [] and cur = ref [] and start = ref 0 in
  let flush () =
    (match String.trim (inline (String.concat " " (List.rev_map String.trim !cur))) with
    | "" -> ()
    | text -> out := { text; line = !start } :: !out);
    cur := []
  in
  let add i l =
    if !cur = [] then start := i + 1;
    cur := l :: !cur
  in
  (* Front matter: a --- line first, up to the next. *)
  let first =
    if n > 0 && String.trim lines.(0) = "---" then
      let rec close i =
        if i >= n then 0 else if String.trim lines.(i) = "---" then i + 1 else close (i + 1)
      in
      close 1
    else 0
  in
  let i = ref first and fenced = ref false and comment = ref false and after_blank = ref true in
  while !i < n do
    let l = lines.(!i) in
    let k = !i in
    incr i;
    if !comment then (if Lfm_base.Text.contains l "-->" then comment := false)
    else if !fenced then (if fence l then fenced := false)
    else if fence l then (
      flush ();
      fenced := true)
    else if String.starts_with ~prefix:"<!--" (String.trim l) then (
      flush ();
      if not (Lfm_base.Text.contains l "-->") then comment := true)
    else if blank l then (
      flush ();
      after_blank := true)
    else if indent l >= 4 && !after_blank && !cur = [] then () (* indented code *)
    else begin
      after_blank := false;
      match heading l with
      | Some h ->
          flush ();
          add k h;
          flush ()
      | None -> (
          if quote l || table l || definition l then flush ()
          else if setext l && !cur <> [] then flush () (* the heading above stays its own block *)
          else if rule_line l then flush ()
          else
            match item l with
            | Some t ->
                flush ();
                add k t
            | None -> add k l)
    end
  done;
  flush ();
  List.rev !out

(* ── Tests ── *)

let%test "plain text: blocks between blank lines, lines joined, line numbers kept" =
  of_text "First line\nwraps here.\n\n\nSecond block.\r\n"
  = [ { text = "First line wraps here."; line = 1 }; { text = "Second block."; line = 5 } ]

let%test "markdown: prose kept, everything that is not the author's prose left out" =
  let md =
    "---\n\
     title: X\n\
     ---\n\
     # A title\n\n\
     Some **bold** and _soft_ text with a [link](http://x.dev) and `code`.\n\n\
     ```\n\
     let x = 1\n\
     ```\n\n\
     > A quoted line.\n\n\
     | a | b |\n\
     |---|---|\n\n\
     - First item\n\
     - Second item\n\n\
     ![a picture](p.png) An image line.\n\n\
     <!-- hidden\n\
     still hidden -->\n\
     [ref]: http://x.dev\n\n\
    \    indented code\n\n\
     Setext\n\
     ======\n"
  in
  List.map (fun b -> (b.text, b.line)) (of_markdown md)
  = [
      ("A title", 4);
      ("Some bold and soft text with a link and .", 6);
      ("First item", 17);
      ("Second item", 18);
      ("An image line.", 20);
      ("Setext", 28);
    ]

let%test "an underscore inside a word stays, after an accented letter too; emphasis goes" =
  inline "caf\xc3\xa9_cr\xc3\xa8me and snake_case" = "caf\xc3\xa9_cr\xc3\xa8me and snake_case"
  && inline "_soft_ and _\xc3\xa9t\xc3\xa9_" = "soft and \xc3\xa9t\xc3\xa9"
