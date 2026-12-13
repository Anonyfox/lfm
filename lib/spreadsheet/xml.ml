(* XML 1.0 characters: tab, line feed, return, and everything from space on except the surrogates
   and U+FFFE/U+FFFF. *)
let allowed cp =
  cp = 0x9 || cp = 0xA || cp = 0xD
  || (cp >= 0x20 && cp <= 0xD7FF)
  || (cp >= 0xE000 && cp <= 0xFFFD)
  || (cp >= 0x10000 && cp <= 0x10FFFF)

let special c =
  c = '&' || c = '<' || c = '>' || c = '"' || c = '_' || Char.code c < 0x20 || Char.code c >= 0x80

let escape_into ?(control = false) b s =
  let n = String.length s in
  let i = ref 0 in
  while !i < n do
    (* A run of plain characters at once. *)
    let start = !i in
    while !i < n && not (special (String.unsafe_get s !i)) do
      incr i
    done;
    if !i > start then Buffer.add_substring b s start (!i - start);
    if !i < n then begin
      let c = s.[!i] in
      (match c with
      | '&' -> Buffer.add_string b "&amp;"
      | '<' -> Buffer.add_string b "&lt;"
      | '>' -> Buffer.add_string b "&gt;"
      | '"' -> Buffer.add_string b "&quot;"
      | '_'
        when control
             && !i + 6 < n
             && s.[!i + 1] = 'x'
             && s.[!i + 6] = '_'
             && String.for_all
                  (function '0' .. '9' | 'a' .. 'f' | 'A' .. 'F' -> true | _ -> false)
                  (String.sub s (!i + 2) 4) ->
          Buffer.add_string b "_x005F_"
      | '_' -> Buffer.add_char b '_'
      | c when Char.code c < 0x20 && c <> '\t' && c <> '\n' && c <> '\r' ->
          if control then Buffer.add_string b (Printf.sprintf "_x%04X_" (Char.code c))
      | c when Char.code c < 0x80 -> Buffer.add_char b c
      | _ ->
          let cp, w = Lfm_base.Utf8.decode s !i in
          if allowed cp then Buffer.add_string b (String.sub s !i w);
          i := !i + w - 1);
      incr i
    end
  done

let plain = function '&' | '<' | '>' | '"' -> false | c -> c >= ' ' && c < '\x7f'

let escape s =
  if String.for_all plain s then s
  else
    let b = Buffer.create (String.length s + 16) in
    escape_into b s;
    Buffer.contents b

let add_escaped b s = if String.for_all plain s then Buffer.add_string b s else escape_into b s

let excel_text s =
  let b = Buffer.create (String.length s + 16) in
  escape_into ~control:true b s;
  Buffer.contents b

type node = Element of element | Text of string
and element = { name : string; attrs : (string * string) list; children : node list }

(* The names a sheet repeats for every cell, shared rather than copied: a megabyte of sheet XML
   holds hundreds of thousands of them. *)
let commons = [| "c"; "r"; "s"; "t"; "v"; "f"; "row"; "spans"; "si" |]

let common src start len =
  let rec go i =
    if i = Array.length commons then String.sub src start len
    else
      let c = Array.unsafe_get commons i in
      if String.length c = len && Lfm_base.Text.at src start c then c else go (i + 1)
  in
  go 0

exception Bad of string

let read src =
  let n = String.length src in
  let pos = ref 0 in
  let fail fmt =
    Printf.ksprintf (fun m -> raise (Bad (Printf.sprintf "%s at byte %d" m !pos))) fmt
  in
  let peek k = if !pos + k < n then src.[!pos + k] else '\000' in
  let starts s = Lfm_base.Text.at src !pos s in
  let at c = !pos < n && String.unsafe_get src !pos = c in
  let at2 c d =
    !pos + 1 < n && String.unsafe_get src !pos = c && String.unsafe_get src (!pos + 1) = d
  in
  let skip_ws () =
    while
      !pos < n && (src.[!pos] = ' ' || src.[!pos] = '\t' || src.[!pos] = '\n' || src.[!pos] = '\r')
    do
      incr pos
    done
  in
  let name_char c =
    match c with
    | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | ':' | '-' | '.' -> true
    | c -> Char.code c >= 0x80
  in
  let name () =
    let start = !pos in
    (match peek 0 with
    | 'a' .. 'z' | 'A' .. 'Z' | '_' | ':' -> ()
    | c when Char.code c >= 0x80 -> ()
    | _ -> fail "a name expected");
    while !pos < n && name_char src.[!pos] do
      incr pos
    done;
    common src start (!pos - start)
  in
  let entity b =
    (* at '&' *)
    match String.index_from_opt src !pos ';' with
    | None -> fail "an unterminated entity"
    | Some e ->
        let ent = String.sub src (!pos + 1) (e - !pos - 1) in
        (match ent with
        | "amp" -> Buffer.add_char b '&'
        | "lt" -> Buffer.add_char b '<'
        | "gt" -> Buffer.add_char b '>'
        | "quot" -> Buffer.add_char b '"'
        | "apos" -> Buffer.add_char b '\''
        | _ -> (
            let code =
              if String.length ent > 2 && ent.[0] = '#' && (ent.[1] = 'x' || ent.[1] = 'X') then
                int_of_string_opt ("0x" ^ String.sub ent 2 (String.length ent - 2))
              else if String.length ent > 1 && ent.[0] = '#' then
                int_of_string_opt (String.sub ent 1 (String.length ent - 1))
              else None
            in
            match code with
            | Some cp when allowed cp -> Buffer.add_utf_8_uchar b (Uchar.of_int cp)
            | _ -> fail "an unknown entity &%s;" ent));
        pos := e + 1
  in
  let text_until stop =
    (* Most text holds no entity: one slice. *)
    let start = !pos in
    while
      !pos < n
      &&
      let c = String.unsafe_get src !pos in
      c <> stop && c <> '<' && c <> '&'
    do
      incr pos
    done;
    if !pos >= n || src.[!pos] <> '&' then String.sub src start (!pos - start)
    else
      let b = Buffer.create 64 in
      Buffer.add_substring b src start (!pos - start);
      while !pos < n && src.[!pos] <> stop && src.[!pos] <> '<' do
        if src.[!pos] = '&' then entity b
        else
          (* The run up to the next entity or end, in one piece. *)
          let run = !pos in
          while
            !pos < n
            &&
            let c = String.unsafe_get src !pos in
            c <> stop && c <> '<' && c <> '&'
          do
            incr pos
          done;
          Buffer.add_substring b src run (!pos - run)
      done;
      Buffer.contents b
  in
  let skip_misc () =
    let continue = ref true in
    while !continue do
      skip_ws ();
      if starts "<?" then
        match Lfm_base.Text.find ~from:!pos src "?>" with
        | Some e -> pos := e + 2
        | None -> fail "an unterminated processing instruction"
      else if starts "<!--" then
        match Lfm_base.Text.find ~from:!pos src "-->" with
        | Some e -> pos := e + 3
        | None -> fail "an unterminated comment"
      else continue := false
    done
  in
  let rec element () =
    if peek 0 <> '<' then fail "an element expected";
    incr pos;
    let tag = name () in
    let attrs = ref [] in
    let rec attributes () =
      let had_space =
        !pos < n && (src.[!pos] = ' ' || src.[!pos] = '\t' || src.[!pos] = '\n' || src.[!pos] = '\r')
      in
      skip_ws ();
      match peek 0 with
      | '/' | '>' -> ()
      | _ ->
          if not had_space then fail "a space expected between attributes";
          let a = name () in
          skip_ws ();
          if peek 0 <> '=' then fail "= expected after %s" a;
          incr pos;
          skip_ws ();
          let q = peek 0 in
          if q <> '"' && q <> '\'' then fail "a quoted value expected for %s" a;
          incr pos;
          let v = text_until q in
          if peek 0 <> q then fail "< in the value of %s" a;
          incr pos;
          if List.exists (fun (k, _) -> String.equal k a) !attrs then fail "attribute %s repeated" a;
          attrs := (a, v) :: !attrs;
          attributes ()
    in
    attributes ();
    let attrs = List.rev !attrs in
    if starts "/>" then (
      pos := !pos + 2;
      { name = tag; attrs; children = [] })
    else if peek 0 = '>' then (
      incr pos;
      let children = ref [] in
      let rec content () =
        if !pos >= n then fail "<%s> is not closed" tag
        else if at2 '<' '/' then (
          pos := !pos + 2;
          (* Compared in place: no copy of the closing name. *)
          let m = String.length tag in
          if
            Lfm_base.Text.at src !pos tag
            && not (!pos + m < n && name_char (String.unsafe_get src (!pos + m)))
          then pos := !pos + m
          else fail "</%s> closes <%s>" (name ()) tag;
          skip_ws ();
          if peek 0 <> '>' then fail "> expected";
          incr pos)
        else if at2 '<' '!' && starts "<!--" then (
          (match Lfm_base.Text.find ~from:!pos src "-->" with
          | Some e -> pos := e + 3
          | None -> fail "an unterminated comment");
          content ())
        else if at2 '<' '!' && starts "<![CDATA[" then
          match Lfm_base.Text.find ~from:!pos src "]]>" with
          | Some e ->
              children := Text (String.sub src (!pos + 9) (e - !pos - 9)) :: !children;
              pos := e + 3;
              content ()
          | None -> fail "an unterminated CDATA section"
        else if at '<' then (
          children := Element (element ()) :: !children;
          content ())
        else
          let t = text_until '<' in
          if t <> "" then children := Text t :: !children;
          content ()
      in
      content ();
      { name = tag; attrs; children = List.rev !children })
    else fail "> expected in <%s>" tag
  in
  try
    if starts "\xEF\xBB\xBF" then pos := 3;
    skip_misc ();
    let root = element () in
    skip_misc ();
    if !pos < n then fail "content after the root element";
    Ok root
  with Bad m -> Error m

let local name =
  match String.rindex_opt name ':' with
  | Some i -> String.sub name (i + 1) (String.length name - i - 1)
  | None -> name

(* The checks look up thousands of cells' children and attributes: no list or name copied to do
   it. *)
let rec attr_in k = function
  | [] -> None
  | (k', v) :: rest -> if String.equal k k' then Some v else attr_in k rest

let attr e k = attr_in k e.attrs
let elements e = List.filter_map (function Element x -> Some x | Text _ -> None) e.children

(* [local name = k] for a [k] without a prefix, without making [local name]. *)
let named k name =
  let n = String.length name and m = String.length k in
  let rec tail i = i = m || (name.[n - m + i] = k.[i] && tail (i + 1)) in
  (n = m || (n > m && name.[n - m - 1] = ':')) && tail 0

let rec find_in k = function
  | [] -> None
  | Element x :: _ when named k x.name -> Some x
  | _ :: rest -> find_in k rest

let find e k = find_in k e.children

let find_all e k =
  List.filter_map (function Element x when named k x.name -> Some x | _ -> None) e.children

let text e =
  let b = Buffer.create 32 in
  let rec go e =
    List.iter (function Text t -> Buffer.add_string b t | Element x -> go x) e.children
  in
  go e;
  Buffer.contents b

let%test "escaping: markup, control characters, Excel's own escapes" =
  escape "a<b & \"c\"" = "a&lt;b &amp; &quot;c&quot;"
  && escape "plain" = "plain"
  && escape "bell\007" = "bell"
  && excel_text "bell\007" = "bell_x0007_"
  && excel_text "_x0041_" = "_x005F_x0041_"
  && escape "Wünsche" = "Wünsche"

let%test "the reader: elements, attributes, entities, and what is not well-formed" =
  (match read {|<?xml version="1.0"?><a x="1" y='&lt;2'><b/>t&amp;u<c:d>&#228;</c:d></a>|} with
    | Ok e ->
        e.name = "a"
        && attr e "y" = Some "<2"
        && List.length (elements e) = 2
        && text e = "t&uä"
        && Option.is_some (find e "d")
        && find e "c" = None
        && List.length (find_all e "b") = 1
    | Error _ -> false)
  && List.for_all
       (fun s -> Result.is_error (read s))
       [ "<a>"; "<a></b>"; "<a x=1/>"; "<a>&nope;</a>"; "<a/><b/>"; "<a x=\"1\" x=\"2\"/>"; "" ]
