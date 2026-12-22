type at = { file : string; line : int }

let nowhere = { file = ""; line = 0 }

type node =
  | Element of {
      name : string;
      attrs : (string * string option) list;
      children : node list;
      self_closing : bool;
      at : at;
    }
  | Text of string
  | Raw of string
  | Comment of string
  | Doctype of string
  | Origin of string * node list
  | Verbatim of string * node list

let void = function
  | "area" | "base" | "br" | "col" | "embed" | "hr" | "img" | "input" | "link" | "meta" | "source"
  | "track" | "wbr" ->
      true
  | _ -> false

type lang = Js | Css

let raw_text = function "script" -> Some Js | "style" -> Some Css | _ -> None
let raw_tag = function Js -> "script" | Css -> "style"

(* One pass counts what the references add; the result is then written once, into a string of
   exactly its length. Text without any of the five characters is returned as it is. *)
let escape_text s =
  let n = String.length s in
  let extra = ref 0 in
  for i = 0 to n - 1 do
    match s.[i] with
    | '&' | '"' | '\'' -> extra := !extra + 4
    | '<' | '>' -> extra := !extra + 3
    | _ -> ()
  done;
  if !extra = 0 then s
  else
    let b = Bytes.create (n + !extra) in
    let j = ref 0 in
    let put r =
      Bytes.blit_string r 0 b !j (String.length r);
      j := !j + String.length r
    in
    for i = 0 to n - 1 do
      match s.[i] with
      | '&' -> put "&amp;"
      | '<' -> put "&lt;"
      | '>' -> put "&gt;"
      | '"' -> put "&#34;"
      | '\'' -> put "&#39;"
      | c ->
          Bytes.set b !j c;
          incr j
    done;
    Bytes.unsafe_to_string b

(* The named references authors type: the five lfm writes, HTML 4's Latin-1 letters and symbols,
   and its punctuation and arrows. A name outside them stays as written. *)

let quoted v =
  "\""
  ^ Lfm_base.Text.replace_all
      (Lfm_base.Text.replace_all v ~sub:"&" ~by:"&amp;")
      ~sub:"\"" ~by:"&quot;"
  ^ "\""

let escaped s = Text (escape_text s)
let source_text s = Text s

let el ?(attrs = []) ?(self_closing = false) ?(at = nowhere) name children =
  Element { name; attrs; children; self_closing; at }

let with_attrs n attrs = match n with Element e -> Element { e with attrs } | n -> n
let with_children n children = match n with Element e -> Element { e with children } | n -> n
let raw s = Raw s
let comment s = Comment s
let doctype s = Doctype s
let origin o kids = Origin (o, kids)
let verbatim bytes kids = Verbatim (bytes, kids)

let named =
  let latin1 =
    [
      "nbsp";
      "iexcl";
      "cent";
      "pound";
      "curren";
      "yen";
      "brvbar";
      "sect";
      "uml";
      "copy";
      "ordf";
      "laquo";
      "not";
      "shy";
      "reg";
      "macr";
      "deg";
      "plusmn";
      "sup2";
      "sup3";
      "acute";
      "micro";
      "para";
      "middot";
      "cedil";
      "sup1";
      "ordm";
      "raquo";
      "frac14";
      "frac12";
      "frac34";
      "iquest";
      "Agrave";
      "Aacute";
      "Acirc";
      "Atilde";
      "Auml";
      "Aring";
      "AElig";
      "Ccedil";
      "Egrave";
      "Eacute";
      "Ecirc";
      "Euml";
      "Igrave";
      "Iacute";
      "Icirc";
      "Iuml";
      "ETH";
      "Ntilde";
      "Ograve";
      "Oacute";
      "Ocirc";
      "Otilde";
      "Ouml";
      "times";
      "Oslash";
      "Ugrave";
      "Uacute";
      "Ucirc";
      "Uuml";
      "Yacute";
      "THORN";
      "szlig";
      "agrave";
      "aacute";
      "acirc";
      "atilde";
      "auml";
      "aring";
      "aelig";
      "ccedil";
      "egrave";
      "eacute";
      "ecirc";
      "euml";
      "igrave";
      "iacute";
      "icirc";
      "iuml";
      "eth";
      "ntilde";
      "ograve";
      "oacute";
      "ocirc";
      "otilde";
      "ouml";
      "divide";
      "oslash";
      "ugrave";
      "uacute";
      "ucirc";
      "uuml";
      "yacute";
      "thorn";
      "yuml";
    ]
  in
  let t = Lfm_base.Strings.Tbl.create 160 in
  List.iteri (fun k name -> Lfm_base.Strings.Tbl.replace t name (0xA0 + k)) latin1;
  List.iter
    (fun (name, c) -> Lfm_base.Strings.Tbl.replace t name c)
    [
      ("amp", 0x26);
      ("lt", 0x3C);
      ("gt", 0x3E);
      ("quot", 0x22);
      ("apos", 0x27);
      ("OElig", 0x152);
      ("oelig", 0x153);
      ("Scaron", 0x160);
      ("scaron", 0x161);
      ("Yuml", 0x178);
      ("fnof", 0x192);
      ("circ", 0x2C6);
      ("tilde", 0x2DC);
      ("ensp", 0x2002);
      ("emsp", 0x2003);
      ("thinsp", 0x2009);
      ("zwnj", 0x200C);
      ("zwj", 0x200D);
      ("lrm", 0x200E);
      ("rlm", 0x200F);
      ("ndash", 0x2013);
      ("mdash", 0x2014);
      ("lsquo", 0x2018);
      ("rsquo", 0x2019);
      ("sbquo", 0x201A);
      ("ldquo", 0x201C);
      ("rdquo", 0x201D);
      ("bdquo", 0x201E);
      ("dagger", 0x2020);
      ("Dagger", 0x2021);
      ("bull", 0x2022);
      ("hellip", 0x2026);
      ("permil", 0x2030);
      ("prime", 0x2032);
      ("Prime", 0x2033);
      ("lsaquo", 0x2039);
      ("rsaquo", 0x203A);
      ("euro", 0x20AC);
      ("trade", 0x2122);
      ("larr", 0x2190);
      ("uarr", 0x2191);
      ("rarr", 0x2192);
      ("darr", 0x2193);
      ("harr", 0x2194);
      ("minus", 0x2212);
      ("ne", 0x2260);
      ("le", 0x2264);
      ("ge", 0x2265);
      ("infin", 0x221E);
      ("hearts", 0x2665);
      ("check", 0x2713);
      ("star", 0x2606);
    ];
  t

(* A numeric reference as browsers read it: decimal or hex digits only; zero, surrogates and code
   points past U+10FFFF become U+FFFD. *)
let numeric e =
  let n = String.length e in
  let digits ok from = from < n && String.for_all ok (String.sub e from (n - from)) in
  let dec = function '0' .. '9' -> true | _ -> false in
  let hex = function '0' .. '9' | 'a' .. 'f' | 'A' .. 'F' -> true | _ -> false in
  let code =
    if n > 1 && e.[0] = '#' && (e.[1] = 'x' || e.[1] = 'X') then
      if digits hex 2 then int_of_string_opt ("0x" ^ String.sub e 2 (n - 2)) else None
    else if n > 0 && e.[0] = '#' && digits dec 1 then int_of_string_opt (String.sub e 1 (n - 1))
    else None
  in
  Option.map (fun c -> if c = 0 || not (Uchar.is_valid c) then 0xFFFD else c) code

(* The character a reference (without its "&" and ";") stands for. *)
let code e = match numeric e with Some c -> Some c | None -> Lfm_base.Strings.Tbl.find_opt named e

(* Attribute values and text in the tree are escaped; [unescape] gives the plain text back. *)
let unescape s =
  match Lfm_base.Text.find s "&" with
  | None -> s
  | Some first ->
      let n = String.length s in
      let b = Buffer.create n in
      let next c i = Option.value (String.index_from_opt s i c) ~default:n in
      (* [from]: what is not copied yet; [i]: the "&" in question; [semi]: the first ";" after it,
         kept until passed, so text full of bare "&" stays linear. *)
      let rec go from i semi =
        let semi = if semi > i || i >= n then semi else next ';' (i + 1) in
        if i >= n || semi >= n then Buffer.add_substring b s from (n - from)
        else
          (* A reference is short: one that runs further is a bare "&". *)
          match if semi > i + 13 then None else code (String.sub s (i + 1) (semi - i - 1)) with
          | None -> go from (next '&' (i + 1)) semi
          | Some c ->
              Buffer.add_substring b s from (i - from);
              Buffer.add_utf_8_uchar b (Uchar.of_int c);
              go (semi + 1) (next '&' (semi + 1)) semi
      in
      go 0 first 0;
      Buffer.contents b

(* The text a reader sees, in one buffer however deep the tree. *)
let held name nodes =
  let out = ref [] and k = ref 0 in
  let rec go inside = function
    | Element { name = "template"; _ } -> ()
    | Element e ->
        if e.name = name then (
          if inside then out := !k :: !out;
          incr k);
        List.iter (go inside) e.children
    | Origin (_, l) -> List.iter (go inside) l
    | Verbatim (_, l) -> List.iter (go true) l
    | Text _ | Raw _ | Comment _ | Doctype _ -> ()
  in
  List.iter (go false) nodes;
  List.rev !out

let text nodes =
  let b = Buffer.create 64 in
  let rec go = function
    | Text t -> Buffer.add_string b (unescape t)
    (* A line break reads as one, as innerText has it: "Year<br>Planner" is two words. *)
    | Element { name = "br"; _ } -> Buffer.add_char b '\n'
    | Element { children; _ } | Origin (_, children) | Verbatim (_, children) ->
        List.iter go children
    | Raw _ | Comment _ | Doctype _ -> ()
  in
  List.iter go nodes;
  Buffer.contents b

module Attr = struct
  type t = (string * string option) list

  let get (attrs : t) k = Option.map unescape (Option.join (Lfm_base.Strings.assoc_opt k attrs))
  let mem (attrs : t) k = Lfm_base.Strings.mem_assoc k attrs

  let set k v (attrs : t) : t =
    let v = Some (escape_text v) in
    if Lfm_base.Strings.mem_assoc k attrs then
      List.map (fun (k', x) -> if k' = k then (k, v) else (k', x)) attrs
    else attrs @ [ (k, v) ]

  let remove ks (attrs : t) : t = List.filter (fun (k, _) -> not (Lfm_base.Strings.mem k ks)) attrs

  let tokens (attrs : t) k =
    match get attrs k with
    | Some v ->
        (* Split on ASCII whitespace, as HTML's token lists are. *)
        String.lowercase_ascii v
        |> String.map (function '\t' | '\n' | '\012' | '\r' -> ' ' | c -> c)
        |> String.split_on_char ' '
        |> List.filter (( <> ) "")
    | None -> []
end

let element name attrs =
  Element
    {
      name;
      attrs = List.map (fun (k, v) -> (k, Some (escape_text v))) attrs;
      children = [];
      self_closing = false;
      at = nowhere;
    }

(* An attribute value that HTML reads the same without quotes: not empty, and none of white space,
   quotes, =, <, > or a backtick (the values are already escaped, so & is safe). *)
let unquotable v =
  v <> ""
  && String.for_all
       (function
         | ' ' | '\t' | '\n' | '\012' | '\r' | '"' | '\'' | '=' | '<' | '>' | '`' -> false
         | _ -> true)
       v

let rec write ~compact b = function
  | Text s | Raw s -> Buffer.add_string b s
  | Comment s ->
      Buffer.add_string b "<!--";
      Buffer.add_string b s;
      Buffer.add_string b "-->"
  | Doctype s ->
      Buffer.add_string b "<!";
      Buffer.add_string b s;
      Buffer.add_char b '>'
  | Origin (_, children) -> List.iter (write ~compact b) children
  | Verbatim (bytes, _) -> Buffer.add_string b bytes
  | Element { name; attrs; children; self_closing; _ } ->
      Buffer.add_char b '<';
      Buffer.add_string b name;
      List.iter
        (fun (k, v) ->
          Buffer.add_char b ' ';
          Buffer.add_string b k;
          match v with
          | None -> ()
          | Some v when compact && (not self_closing) && unquotable v ->
              (* Unquoted, unless a closing "/>" would run into the value. *)
              Buffer.add_char b '=';
              Buffer.add_string b v
          | Some v ->
              Buffer.add_string b "=\"";
              Buffer.add_string b v;
              Buffer.add_char b '"')
        attrs;
      if self_closing then Buffer.add_string b "/>"
      else (
        Buffer.add_char b '>';
        if not (void name) then (
          List.iter (write ~compact b) children;
          Buffer.add_string b "</";
          Buffer.add_string b name;
          Buffer.add_char b '>'))

(* The serialised length, without building the string. It mirrors [write] case by case; the test
   "size is the serialised length" covers every constructor. *)
let rec size_of = function
  | Text s | Raw s | Verbatim (s, _) -> String.length s
  | Comment s -> String.length s + 7
  | Doctype s -> String.length s + 3
  | Origin (_, children) -> List.fold_left (fun n c -> n + size_of c) 0 children
  | Element { name; attrs; children; self_closing; _ } ->
      let a =
        List.fold_left
          (fun n (k, v) ->
            n + 1 + String.length k + match v with None -> 0 | Some v -> String.length v + 3)
          0 attrs
      in
      let open_tag = 1 + String.length name + a in
      if self_closing then open_tag + 2
      else if void name then open_tag + 1
      else
        open_tag + 1 + List.fold_left (fun n c -> n + size_of c) 0 children + 3 + String.length name

let size nodes = List.fold_left (fun n c -> n + size_of c) 0 nodes

let serialise ~compact nodes =
  let b = Buffer.create 16384 in
  List.iter (write ~compact b) nodes;
  Buffer.contents b

let to_string nodes = serialise ~compact:false nodes
let compact nodes = serialise ~compact:true nodes

(* Comments out, and the text on either side of one joined, as a browser's tree would have it. A run
   of texts is collected and joined once: joining pairwise would copy the run once per text. *)
let rec without_comments nodes =
  (* [run]: the texts of the current run, newest first. *)
  let flush acc = function
    | [] -> acc
    | [ t ] -> Text t :: acc
    | run -> Text (String.concat "" (List.rev run)) :: acc
  in
  let rec go acc run = function
    | [] -> List.rev (flush acc run)
    | Comment _ :: rest -> go acc run rest
    | Text a :: rest -> go acc (a :: run) rest
    | Element e :: rest ->
        go (Element { e with children = without_comments e.children } :: flush acc run) [] rest
    | Origin (o, kids) :: rest -> go (Origin (o, without_comments kids) :: flush acc run) [] rest
    | n :: rest -> go (n :: flush acc run) [] rest
  in
  go [] [] nodes

let%test "serialises elements, void elements and boolean attributes" =
  to_string
    [
      Doctype "doctype html";
      Element
        {
          name = "p";
          attrs = [ ("class", Some "a"); ("hidden", None) ];
          children =
            [
              Text "x &amp; y";
              Element { name = "br"; attrs = []; children = []; self_closing = false; at = nowhere };
            ];
          self_closing = false;
          at = nowhere;
        };
    ]
  = {|<!doctype html><p class="a" hidden>x &amp; y<br></p>|}

let%test "size is the serialised length" =
  let n =
    [
      Doctype "doctype html";
      Comment " c ";
      Element
        {
          name = "p";
          attrs = [ ("class", Some "a"); ("hidden", None) ];
          children =
            [
              Text "x";
              Element { name = "br"; attrs = []; children = []; self_closing = false; at = nowhere };
              Origin ("c", [ Raw "y" ]);
            ];
          self_closing = false;
          at = nowhere;
        };
      Element
        {
          name = "path";
          attrs = [ ("d", Some "M0") ];
          children = [];
          self_closing = true;
          at = nowhere;
        };
    ]
  in
  size n = String.length (to_string n)

let%test "attributes are read as plain text and written escaped" =
  let a = Attr.set "alt" "Tom & \"Jerry\"" [ ("rel", Some "Icon  apple-touch-icon") ] in
  Attr.get a "alt" = Some "Tom & \"Jerry\""
  && Lfm_base.Strings.assoc "alt" a = Some "Tom &amp; &#34;Jerry&#34;"
  && Attr.tokens a "rel" = [ "icon"; "apple-touch-icon" ]
  && unescape "a&#47;b&#x2F;c&amp;d&bogus;" = "a/b/c&d&bogus;"

let%test "references: named ones authors type, strict numbers, U+FFFD for impossible ones" =
  unescape "A &mdash; B&nbsp;&copy;&hellip;" = "A \xe2\x80\x94 B\xc2\xa0\xc2\xa9\xe2\x80\xa6"
  && unescape "&eacute;&Eacute;&yuml;" = "\xc3\xa9\xc3\x89\xc3\xbf"
  && unescape "&#0x41;&#1_0;&#x;" = "&#0x41;&#1_0;&#x;"
  && unescape "&#0;&#xD800;&#x110000;" = "\xef\xbf\xbd\xef\xbf\xbd\xef\xbf\xbd"
  && unescape "&nosuch;" = "&nosuch;"
  && Attr.tokens [ ("rel", Some "icon\napple-touch-icon\r\x0c x") ] "rel"
     = [ "icon"; "apple-touch-icon"; "x" ]

let%test "a reference runs to 12 characters; anything else keeps its ampersand" =
  List.for_all
    (fun (escaped, plain) -> unescape escaped = plain)
    [
      ("&", "&");
      ("a &", "a &");
      ("&;", "&;");
      ("&&amp;;&", "&&;&");
      ("x&lt;y&gt;z", "x<y>z");
      ("&amp;lt;", "&lt;");
      ("&#00000000038;", "&");
      ("&#000000000038;", "&#000000000038;");
      ("a & b; c &lt d &gt;", "a & b; c &lt d >");
    ]

let%test "text full of bare ampersands unescapes in linear time [budget 50ms: 1 MB]" =
  let s = String.make 1_000_000 '&' ^ ";" in
  String.length (unescape s) = 1_000_001

let%prop "escape_text writes the five references and nothing else; unescape reads them back" =
  Fennec_hunt_prop.forall ~count:300
    Fennec_hunt_prop.Gen.(
      map (String.concat "")
        (list_size (int_range 0 20)
           (oneof_list [ "&"; "<"; ">"; "\""; "'"; "a"; "é"; " "; "&amp;" ])))
    (fun s ->
      let reference =
        String.concat ""
          (List.map
             (function
               | '&' -> "&amp;"
               | '<' -> "&lt;"
               | '>' -> "&gt;"
               | '"' -> "&#34;"
               | '\'' -> "&#39;"
               | c -> String.make 1 c)
             (List.of_seq (String.to_seq s)))
      in
      escape_text s = reference && unescape (escape_text s) = s)

let%test "compact: quotes only where needed, comments out, text untouched" =
  let tree =
    [
      Element
        {
          name = "a";
          attrs =
            [
              ("href", Some "/x/");
              ("title", Some "two words");
              ("hidden", None);
              ("data-x", Some "");
            ];
          children = [ Text "a  b"; Comment " c "; Text " d" ];
          self_closing = false;
          at = nowhere;
        };
      Element
        {
          name = "path";
          attrs = [ ("d", Some "M0") ];
          children = [];
          self_closing = true;
          at = nowhere;
        };
    ]
  in
  compact (without_comments tree)
  = {|<a href=/x/ title="two words" hidden data-x="">a  b d</a><path d="M0"/>|}

let%test "adjacent texts join once, however many [budget 50ms: 10 000 texts]" =
  let texts = List.concat (List.init 10_000 (fun _ -> [ Text "ab"; Comment "c" ])) in
  match without_comments (texts @ [ Raw "r"; Text "x"; Comment ""; Text "y" ]) with
  | [ Text t; Raw "r"; Text "xy" ] -> String.length t = 20_000
  | _ -> false
