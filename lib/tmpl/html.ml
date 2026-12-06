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

let rec write b = function
  | Text s | Raw s -> Buffer.add_string b s
  | Comment s -> Buffer.add_string b ("<!--" ^ s ^ "-->")
  | Doctype s -> Buffer.add_string b ("<!" ^ s ^ ">")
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

(* The serialised length, without building the string. *)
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
