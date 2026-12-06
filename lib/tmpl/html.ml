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
