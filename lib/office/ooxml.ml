(* Text and attribute values: the five specials escaped, characters XML 1.0 cannot hold dropped. *)
let add_esc b s =
  String.iter
    (fun c ->
      match c with
      | '&' -> Buffer.add_string b "&amp;"
      | '<' -> Buffer.add_string b "&lt;"
      | '>' -> Buffer.add_string b "&gt;"
      | '"' -> Buffer.add_string b "&#34;"
      | '\'' -> Buffer.add_string b "&#39;"
      | '\t' | '\n' | '\r' -> Buffer.add_char b c
      | c when Char.code c < 0x20 -> ()
      | c -> Buffer.add_char b c)
    s

let esc s =
  let b = Buffer.create (String.length s + 8) in
  add_esc b s;
  Buffer.contents b

let decl = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"

let%test "Word and PowerPoint keep UTF-8 and XML whitespace and escape both quotes numerically" =
  let input = String.init 32 Char.chr ^ {|<&>"'𝄞é|} in
  let expected = "\t\n\r" ^ {|&lt;&amp;&gt;&#34;&#39;𝄞é|} in
  let b = Buffer.create 8 in
  Buffer.add_string b "before";
  add_esc b input;
  esc "" = "" && esc input = expected && Buffer.contents b = "before" ^ expected
