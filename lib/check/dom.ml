module H = Lfm_html.Html

type t = {
  name : string array;
  tag : Tag.t array;
  attrs : H.Attr.t array;
  kids : H.node list array;
  parent : int array;
  last : int array;
  depth : int array;
  flags : int array;
  at : H.at array;
}

(* Per element: what holds for it, computed on the way down so no rule walks up. *)
let foreign_bit = 1
let template_bit = 2
let hidden_bit = 4
let inactive_bit = 8
let aria_hidden_bit = 16
let closed_bit = 32
let reason_bit = 64

(* The namespace an element's children are parsed in. *)
type ns = Html_ns | Svg | Math

let has_upper s = String.exists (fun c -> c >= 'A' && c <= 'Z') s
let lower s = if has_upper s then String.lowercase_ascii s else s
let ci = Lfm_base.Text.equal_ci

let lower_attrs attrs =
  if List.exists (fun (k, _) -> has_upper k) attrs then List.map (fun (k, v) -> (lower k, v)) attrs
  else attrs

let rec count acc = function
  | [] -> acc
  | H.Element { children; _ } :: rest -> count (count (acc + 1) children) rest
  | H.Origin (_, kids) :: rest -> count (count acc kids) rest
  | _ :: rest -> count acc rest

let html_annotation attrs =
  match H.Attr.get attrs "encoding" with
  | Some e ->
      let e = String.trim e in
      ci e "text/html" || ci e "application/xhtml+xml"
  | None -> false

(* The first element child named summary: the one a closed details still shows. *)
let rec first_summary = function
  | [] -> None
  | (H.Element { name; _ } as n) :: _ -> if ci name "summary" then Some n else None
  | H.Origin (_, kids) :: rest -> (
      match first_element kids with
      | Some (H.Element { name; _ } as n) -> if ci name "summary" then Some n else None
      | _ -> first_summary rest)
  | _ :: rest -> first_summary rest

and first_element = function
  | [] -> None
  | (H.Element _ as n) :: _ -> Some n
  | H.Origin (_, kids) :: rest -> (
      match first_element kids with Some _ as r -> r | None -> first_element rest)
  | _ :: rest -> first_element rest

let build ?at nodes =
  let n = count 0 nodes in
  let d =
    {
      name = Array.make n "";
      tag = Array.make n Tag.other;
      attrs = Array.make n [];
      kids = Array.make n [];
      parent = Array.make n (-1);
      last = Array.make n 0;
      depth = Array.make n 0;
      flags = Array.make n 0;
      at = Array.make n H.nowhere;
    }
  in
  let at_of = at in
  let next = ref 0 in
  (* [ns]: the namespace the nodes are parsed in; [inherited]: the flags their parent passes on;
     [summary]: inside a closed details, the one child that stays active. *)
  let rec nodes_in ~parent ~depth ~ns ~inherited ~shown = function
    | [] -> ()
    | node :: rest ->
        (match node with
        | H.Element { name; attrs; children; at; _ } as el ->
            let i = !next in
            incr next;
            let own_ns =
              match ns with
              | Html_ns -> if ci name "svg" then Svg else if ci name "math" then Math else Html_ns
              | foreign -> foreign
            in
            let html = own_ns = Html_ns in
            let name = if html then lower name else name in
            let attrs = if html then lower_attrs attrs else attrs in
            let inactive_here = match shown with Some s when s != el -> true | _ -> false in
            let flags =
              inherited
              lor (if html then 0 else foreign_bit)
              lor (if inactive_here then inactive_bit lor closed_bit else 0)
              lor (if html && H.Attr.mem attrs "hidden" then hidden_bit lor inactive_bit
                   else if html && H.Attr.mem attrs "inert" then inactive_bit
                   else 0)
              lor (if H.Attr.get attrs "aria-hidden" = Some "true" then aria_hidden_bit else 0)
              lor
              match H.Attr.get attrs "data-reason" with
              | Some r when String.trim r <> "" -> reason_bit
              | _ -> 0
            in
            d.name.(i) <- name;
            d.tag.(i) <- (if html then Tag.of_name name else Tag.other);
            d.attrs.(i) <- attrs;
            d.kids.(i) <- children;
            d.parent.(i) <- parent;
            d.depth.(i) <- depth;
            d.flags.(i) <- flags;
            d.at.(i) <- (match at_of with Some f -> f i | None -> at);
            let child_ns =
              match own_ns with
              | Html_ns -> Html_ns
              | Svg ->
                  if ci name "foreignObject" || ci name "desc" || ci name "title" then Html_ns
                  else Svg
              | Math ->
                  if
                    ci name "mi" || ci name "mo" || ci name "mn" || ci name "ms" || ci name "mtext"
                    || (ci name "annotation-xml" && html_annotation attrs)
                  then Html_ns
                  else Math
            in
            let template = html && name = "template" in
            let closed =
              html && (name = "dialog" || name = "details") && not (H.Attr.mem attrs "open")
            in
            let pass =
              flags land lnot foreign_bit lor if template then template_bit lor inactive_bit else 0
            in
            let shown =
              if not closed then None
              else if name = "details" then
                (* Everything but the summary; a details without one shows nothing. *)
                Some (Option.value (first_summary children) ~default:el)
              else Some el
            in
            nodes_in ~parent:i ~depth:(depth + 1) ~ns:child_ns ~inherited:pass ~shown children;
            d.last.(i) <- !next - 1
        | H.Origin (_, kids) -> nodes_in ~parent ~depth ~ns ~inherited ~shown kids
        | _ -> ());
        nodes_in ~parent ~depth ~ns ~inherited ~shown rest
  in
  nodes_in ~parent:(-1) ~depth:0 ~ns:Html_ns ~inherited:0 ~shown:None nodes;
  d

let length d = Array.length d.name
let name d i = d.name.(i)
let tag d i = d.tag.(i)
let is d i t = d.tag.(i) = t
let attrs d i = d.attrs.(i)
let attr d i k = H.Attr.get d.attrs.(i) k
let has d i k = H.Attr.mem d.attrs.(i) k
let children d i = d.kids.(i)
let text d i = H.text d.kids.(i)

let raw d i =
  match d.kids.(i) with
  | [ H.Raw s ] -> s
  | [] -> ""
  | kids -> String.concat "" (List.filter_map (function H.Raw s -> Some s | _ -> None) kids)

let parent d i = d.parent.(i)
let last d i = d.last.(i)
let depth d i = d.depth.(i)
let first_child d i = if d.last.(i) > i then i + 1 else -1

let next_sibling d i =
  let j = d.last.(i) + 1 in
  if j < Array.length d.name && d.parent.(j) = d.parent.(i) then j else -1

let flag d i b = d.flags.(i) land b <> 0
let foreign d i = flag d i foreign_bit
let in_template d i = flag d i template_bit
let hidden d i = flag d i hidden_bit
let inactive d i = flag d i inactive_bit
let aria_hidden d i = flag d i aria_hidden_bit
let closed d i = flag d i closed_bit
let reasoned d i = flag d i reason_bit
let at d i = d.at.(i)

let label d i =
  let base = d.name.(i) in
  let more =
    match attr d i "id" with
    | Some id when id <> "" -> "#" ^ id
    | _ -> ( match H.Attr.tokens d.attrs.(i) "class" with c :: _ -> "." ^ c | [] -> "")
  in
  let s = base ^ more in
  (* Cut by code point: an id or class in any script stays valid UTF-8. *)
  "<" ^ (if Lfm_base.Utf8.length s > 80 then Lfm_base.Utf8.sub s 0 80 ^ "…" else s) ^ ">"

(* ── Tests: on the browser's tree, from the real parser ── *)

let%fixture dom s =
  match Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = s; charset = Some "utf-8" }) ] with
  | Ok [ ((), Ok d) ] -> build d.nodes
  | _ -> failwith "parse"

let%fixture find d name =
  let rec go i =
    if i >= length d then failwith name else if d.name.(i) = name then i else go (i + 1)
  in
  go 0

let%test "pre-order with parents, depths, subtree ranges and siblings" =
  let d = dom "<!doctype html><title>t</title><ul><li>a<li>b <i>c</i></ul><p>x" in
  let html = find d "html" and ul = find d "ul" and p = find d "p" in
  let li2 = next_sibling d (first_child d ul) in
  length d = 9
  && parent d html = -1
  && depth d (find d "i") = 4
  && last d ul = find d "i"
  && name d li2 = "li"
  && parent d (find d "i") = li2
  && next_sibling d li2 = -1
  && first_child d p = -1
  && last d html = p
  && text d ul = "ab c"

let%test "namespaces follow the parser: SVG and MathML, and their HTML integration points" =
  let d =
    dom
      {|<body><svg viewBox="0 0 1 1"><a href="#"><title>T<b>x</b></title></a><foreignObject><p>h</p></foreignObject></svg><math><mi><i>m</i></mi><annotation-xml encoding="text/html"><div>d</div></annotation-xml></math>|}
  in
  let svg = find d "svg" in
  foreign d svg
  && tag d svg = Tag.other
  && foreign d (svg + 1)
  && tag d (svg + 1) = Tag.other
  && (not (foreign d (find d "b")))
  && name d (find d "foreignObject") = "foreignObject"
  && (not (foreign d (find d "p")))
  && is d (find d "p") (Tag.v "p")
  && (not (foreign d (find d "i")))
  && not (foreign d (find d "div"))

let%test "templates, hidden, inert and closed dialogs and details are inactive; a summary is not" =
  let d =
    dom
      {|<body><template><a href="/t">t</a></template><div hidden><span>h</span></div><section inert><button>b</button></section><dialog><input></dialog><details><summary>S <em>e</em></summary><p>body</p></details><details open><p id=o>open</p></details><dialog open><q>q</q></dialog>|}
  in
  let a = find d "a" in
  in_template d a && inactive d a
  && (not (in_template d (find d "template")))
  && hidden d (find d "span")
  && inactive d (find d "span")
  && inactive d (find d "button")
  && (not (hidden d (find d "button")))
  && inactive d (find d "input")
  && (not (inactive d (find d "summary")))
  && (not (inactive d (find d "em")))
  && inactive d (find d "p")
  && (not (inactive d (find d "details")))
  && (not (inactive d (find d "q")))
  && (not (inactive d (last d (find d "html"))))
  && closed d (find d "input")
  && closed d (find d "p")
  && (not (closed d (find d "em")))
  && (not (closed d (find d "button")))
  && aria_hidden (dom "<div aria-hidden=true><i>x</i></div>") 4
  && reasoned (dom "<div data-reason=\"R3: brand\"><i>x</i></div>") 4
  && (not (reasoned (dom "<div data-reason=\" \"><i>x</i></div>") 4))
  && not (aria_hidden (dom "<div aria-hidden=false><i>x</i></div>") 4)

let%test "attributes read as plain text, names lowercase; labels name the element" =
  let d =
    dom {|<body><a ID="buy" href="/a?x=1&amp;y=2" data-x>Buy</a><div class="card big">c</div>|}
  in
  let a = find d "a" and div = find d "div" in
  attr d a "href" = Some "/a?x=1&y=2"
  && has d a "data-x"
  && attr d a "data-x" = Some ""
  && attr d a "id" = Some "buy"
  && label d a = "<a#buy>"
  && label d div = "<div.card>"
  && label d (find d "body") = "<body>"

let%test "positions come from the tree, or from [at] when given" =
  let d = dom "<p>\n<i>x</i>" in
  let i = find d "i" in
  (at d i).line = 2
  && at (build ~at:(fun _ -> { file = "t.html"; line = 9 }) [ Lfm_html.Html.element "i" [] ]) 0
     = { file = "t.html"; line = 9 }

let%test "the flattening walks a deep page in linear time [budget 100ms: 100 000 elements]" =
  let rec nest n acc =
    if n = 0 then acc
    else
      nest (n - 1)
        [
          ( Lfm_html.Html.element "div" [] |> function
            | Lfm_html.Html.Element e -> Lfm_html.Html.Element { e with children = acc }
            | x -> x );
        ]
  in
  let d = build (nest 100_000 []) in
  length d = 100_000 && depth d 99_999 = 99_999 && last d 0 = 99_999
