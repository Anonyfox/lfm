(* The document head's sharing and icon tags, read and written as plain text. *)
module H = Lfm_html.Html

(* A <meta>'s key: its property, else its name, lowercase. *)
let key attrs =
  match (H.Attr.get attrs "property", H.Attr.get attrs "name") with
  | Some p, _ | None, Some p -> Some (String.lowercase_ascii p)
  | None, None -> None

let metas html =
  let t = Hashtbl.create 16 in
  let rec go = function
    | H.Element { name = "meta"; attrs; _ } -> (
        match key attrs with
        | Some k when not (Hashtbl.mem t k) ->
            Hashtbl.replace t k (Option.value ~default:"" (H.Attr.get attrs "content"))
        | _ -> ())
    | H.Element { children; _ } | H.Origin (_, children) -> List.iter go children
    | _ -> ()
  in
  List.iter go html;
  t

let rec title = function
  | [] -> None
  | H.Element { name = "title"; children; _ } :: _ -> Some (H.text children)
  | (H.Element { children; _ } | H.Origin (_, children)) :: rest -> (
      match title children with Some t -> Some t | None -> title rest)
  | _ :: rest -> title rest

let links html =
  let t = Hashtbl.create 4 in
  let rec go = function
    | H.Element { name = "link"; attrs; _ } ->
        List.iter (fun r -> Hashtbl.replace t r ()) (H.Attr.tokens attrs "rel")
    | H.Element { children; _ } | H.Origin (_, children) -> List.iter go children
    | _ -> ()
  in
  List.iter go html;
  Hashtbl.mem t

let meta attr k content = H.element "meta" [ (attr, k); ("content", content) ]

(* Insert after the last <meta> whose key satisfies [after]; at the head's end when there is none. *)
let insert ~after extra html =
  if extra = [] then html
  else
    let rec place = function
      | [] -> ([], false)
      | (H.Element { name = "meta"; attrs; _ } as m) :: rest when after (key attrs) -> (
          match place rest with
          | rest', true -> (m :: rest', true)
          | _ -> ((m :: extra) @ rest, true))
      | H.Element e :: rest -> (
          match place e.children with
          | children, true -> (H.Element { e with children } :: rest, true)
          | _ ->
              let rest', ok = place rest in
              (H.Element e :: rest', ok))
      | n :: rest ->
          let rest', ok = place rest in
          (n :: rest', ok)
    in
    match place html with html, true -> html | _ -> fst (Refs.append_to "head" extra html)

let%test "metas, title, links; insertion after the last match" =
  let head l =
    [ H.Element { name = "head"; attrs = []; children = l; self_closing = false; at = H.nowhere } ]
  in
  let h =
    head
      [
        H.Element
          {
            name = "title";
            attrs = [];
            children = [ H.Text "A &amp; B" ];
            self_closing = false;
            at = H.nowhere;
          };
        meta "property" "og:image" "x";
        meta "property" "og:title" "t";
        H.element "link" [ ("rel", "Icon") ];
      ]
  in
  let m = metas h in
  Hashtbl.find m "og:image" = "x"
  && title h = Some "A & B"
  && links h "icon"
  && H.to_string (insert ~after:(fun k -> k = Some "og:image") [ meta "name" "n" "v" ] h)
     = "<head><title>A &amp; B</title><meta property=\"og:image\" content=\"x\"><meta name=\"n\" \
        content=\"v\"><meta property=\"og:title\" content=\"t\"><link rel=\"Icon\"></head>"
