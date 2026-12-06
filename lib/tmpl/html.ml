type node =
  | Element of {
      name : string;
      attrs : (string * string option) list;
      children : node list;
      self_closing : bool;
    }
  | Text of string
  | Raw of string
  | Comment of string
  | Doctype of string
  | Origin of string * node list

let void = function
  | "area" | "base" | "br" | "col" | "embed" | "hr" | "img" | "input" | "link" | "meta" | "source"
  | "track" | "wbr" ->
      true
  | _ -> false

let raw_text = function "script" | "style" -> true | _ -> false

let escape_text s =
  if not (String.exists (function '&' | '<' | '>' | '"' | '\'' -> true | _ -> false) s) then s
  else
    let b = Buffer.create (String.length s + 16) in
    String.iter
      (function
        | '&' -> Buffer.add_string b "&amp;"
        | '<' -> Buffer.add_string b "&lt;"
        | '>' -> Buffer.add_string b "&gt;"
        | '"' -> Buffer.add_string b "&#34;"
        | '\'' -> Buffer.add_string b "&#39;"
        | c -> Buffer.add_char b c)
      s;
    Buffer.contents b

(* Attribute values and text in the tree are escaped; [unescape] gives the plain text back: the five
   entities lfm writes, and numeric references. *)
let unescape s =
  if not (String.contains s '&') then s
  else
    let b = Buffer.create (String.length s) in
    let n = String.length s in
    let rec go i =
      if i < n then
        if s.[i] <> '&' then (
          Buffer.add_char b s.[i];
          go (i + 1))
        else
          match String.index_from_opt s i ';' with
          | Some j when j - i <= 10 -> (
              let e = String.sub s (i + 1) (j - i - 1) in
              let code =
                if String.length e > 1 && e.[0] = '#' then
                  if e.[1] = 'x' || e.[1] = 'X' then
                    int_of_string_opt ("0x" ^ String.sub e 2 (String.length e - 2))
                  else int_of_string_opt (String.sub e 1 (String.length e - 1))
                else None
              in
              match (e, code) with
              | "amp", _ ->
                  Buffer.add_char b '&';
                  go (j + 1)
              | "lt", _ ->
                  Buffer.add_char b '<';
                  go (j + 1)
              | "gt", _ ->
                  Buffer.add_char b '>';
                  go (j + 1)
              | "quot", _ ->
                  Buffer.add_char b '"';
                  go (j + 1)
              | "apos", _ ->
                  Buffer.add_char b '\'';
                  go (j + 1)
              | _, Some c when Uchar.is_valid c ->
                  Buffer.add_utf_8_uchar b (Uchar.of_int c);
                  go (j + 1)
              | _ ->
                  Buffer.add_char b '&';
                  go (i + 1))
          | _ ->
              Buffer.add_char b '&';
              go (i + 1)
    in
    go 0;
    Buffer.contents b

let rec text nodes =
  String.concat ""
    (List.map
       (function
         | Text t -> unescape t
         | Element { children; _ } | Origin (_, children) -> text children
         | Raw _ | Comment _ | Doctype _ -> "")
       nodes)

module Attr = struct
  type t = (string * string option) list

  let get (attrs : t) k = Option.map unescape (Option.join (List.assoc_opt k attrs))
  let mem (attrs : t) k = List.mem_assoc k attrs

  let set k v (attrs : t) : t =
    let v = Some (escape_text v) in
    if List.mem_assoc k attrs then
      List.map (fun (k', x) -> if k' = k then (k, v) else (k', x)) attrs
    else attrs @ [ (k, v) ]

  let remove ks (attrs : t) : t = List.filter (fun (k, _) -> not (List.mem k ks)) attrs

  let tokens (attrs : t) k =
    match get attrs k with
    | Some v ->
        String.split_on_char ' ' (String.lowercase_ascii v)
        |> List.concat_map (String.split_on_char '\t')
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
    }

let rec write b = function
  | Text s | Raw s -> Buffer.add_string b s
  | Comment s ->
      Buffer.add_string b "<!--";
      Buffer.add_string b s;
      Buffer.add_string b "-->"
  | Doctype s ->
      Buffer.add_string b "<!";
      Buffer.add_string b s;
      Buffer.add_char b '>'
  | Origin (_, children) -> List.iter (write b) children
  | Element { name; attrs; children; self_closing } ->
      Buffer.add_char b '<';
      Buffer.add_string b name;
      List.iter
        (fun (k, v) ->
          Buffer.add_char b ' ';
          Buffer.add_string b k;
          match v with
          | None -> ()
          | Some v ->
              Buffer.add_string b "=\"";
              Buffer.add_string b v;
              Buffer.add_char b '"')
        attrs;
      if self_closing then Buffer.add_string b "/>"
      else (
        Buffer.add_char b '>';
        if not (void name) then (
          List.iter (write b) children;
          Buffer.add_string b "</";
          Buffer.add_string b name;
          Buffer.add_char b '>'))

(* The serialised length, without building the string. It mirrors [write] case by case; the test
   "size is the serialised length" covers every constructor. *)
let rec size_of = function
  | Text s | Raw s -> String.length s
  | Comment s -> String.length s + 7
  | Doctype s -> String.length s + 3
  | Origin (_, children) -> List.fold_left (fun n c -> n + size_of c) 0 children
  | Element { name; attrs; children; self_closing } ->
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

let to_string nodes =
  let b = Buffer.create 16384 in
  List.iter (write b) nodes;
  Buffer.contents b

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
              Element { name = "br"; attrs = []; children = []; self_closing = false };
            ];
          self_closing = false;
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
              Element { name = "br"; attrs = []; children = []; self_closing = false };
              Origin ("c", [ Raw "y" ]);
            ];
          self_closing = false;
        };
      Element { name = "path"; attrs = [ ("d", Some "M0") ]; children = []; self_closing = true };
    ]
  in
  size n = String.length (to_string n)

let%test "attributes are read as plain text and written escaped" =
  let a = Attr.set "alt" "Tom & \"Jerry\"" [ ("rel", Some "Icon  apple-touch-icon") ] in
  Attr.get a "alt" = Some "Tom & \"Jerry\""
  && List.assoc "alt" a = Some "Tom &amp; &#34;Jerry&#34;"
  && Attr.tokens a "rel" = [ "icon"; "apple-touch-icon" ]
  && unescape "a&#47;b&#x2F;c&amp;d&bogus;" = "a/b/c&d&bogus;"
