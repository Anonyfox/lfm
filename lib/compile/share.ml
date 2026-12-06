(* Sharing tags assemble fills in (6.2, "What assemble also does"): og:image:alt from socialImage.alt,
   and the X tags from what the page already says. An authored tag is never replaced. *)
module H = Lfm_tmpl.Html
module V = Lfm_tmpl.Value

let lower = String.lowercase_ascii

let key attrs =
  match (Refs.attr attrs "property", Refs.attr attrs "name") with
  | Some p, _ | None, Some p -> Some (lower p)
  | None, None -> None

(* Every <meta> by property or name, with its content as plain text; the <title> text. *)
let read html =
  let metas = Hashtbl.create 16 and title = ref None in
  let rec go = function
    | [] -> ()
    | H.Element { name = "meta"; attrs; _ } :: rest ->
        (match (key attrs, Refs.attr attrs "content") with
        | Some k, Some c when not (Hashtbl.mem metas k) ->
            Hashtbl.replace metas k (Links.unescape c)
        | Some k, None when not (Hashtbl.mem metas k) -> Hashtbl.replace metas k ""
        | _ -> ());
        go rest
    | H.Element { name = "title"; children; _ } :: rest ->
        if !title = None then
          title :=
            Some
              (String.concat ""
                 (List.filter_map
                    (function H.Text t -> Some (Links.unescape t) | _ -> None)
                    children));
        go rest
    | H.Element { children; _ } :: rest ->
        go children;
        go rest
    | H.Origin (_, children) :: rest ->
        go children;
        go rest
    | _ :: rest -> go rest
  in
  go html;
  (metas, !title)

let field (v : V.t) path =
  let rec go v = function
    | [] -> ( match v with V.Str s when String.trim s <> "" -> Some s | _ -> None)
    | k :: rest -> (
        match v with V.Map l -> Option.bind (List.assoc_opt k l) (fun x -> go x rest) | _ -> None)
  in
  go v path

let meta attr k content =
  H.Element
    {
      name = "meta";
      attrs = [ (attr, Some k); ("content", Some (H.escape_text content)) ];
      children = [];
      self_closing = false;
    }

(* An X handle as X shows it: "@name". *)
let handle s =
  let s = String.trim s in
  if s = "" then None else Some (if s.[0] = '@' then s else "@" ^ s)

(* The tags this page lacks, in the order they are added. *)
let missing ~(page : V.t) html =
  let metas, title = read html in
  let has k = Hashtbl.mem metas k in
  let get k =
    match Hashtbl.find_opt metas k with Some c when String.trim c <> "" -> Some c | _ -> None
  in
  let first l = List.find_map (fun x -> x) l in
  let image = has "og:image" || has "twitter:image" in
  let add cond tag = if cond then [ tag ] else [] in
  let alt =
    match field page [ "socialImage"; "alt" ] with
    | Some a when has "og:image" && not (has "og:image:alt") -> [ meta "property" "og:image:alt" a ]
    | _ -> []
  in
  let x = Option.bind (field page [ "social"; "x" ]) handle in
  ( alt,
    add
      (not (has "twitter:card"))
      (meta "name" "twitter:card" (if image then "summary_large_image" else "summary"))
    @ (match first [ get "og:title"; title; field page [ "title" ] ] with
      | Some t when not (has "twitter:title") -> [ meta "name" "twitter:title" t ]
      | _ -> [])
    @ (match first [ get "og:description"; get "description"; field page [ "description" ] ] with
      | Some d when not (has "twitter:description") -> [ meta "name" "twitter:description" d ]
      | _ -> [])
    @
    match x with
    | Some h ->
        add (not (has "twitter:site")) (meta "name" "twitter:site" h)
        @ add (not (has "twitter:creator")) (meta "name" "twitter:creator" h)
    | None -> [] )

(* Insert after the last sharing tag in the head (og:image and its details), or at the head's end. *)
let fill ~page html =
  let alt, x = missing ~page html in
  if alt = [] && x = [] then html
  else
    (* og:image:alt goes right after the image's other details, the X tags after the last og: tag. *)
    let rec place extra after = function
      | [] -> ([], false)
      | (H.Element { name = "meta"; attrs; _ } as m) :: rest when after (key attrs) -> (
          match place extra after rest with
          | rest', true -> (m :: rest', true)
          | _ -> ((m :: extra) @ rest, true))
      | H.Element e :: rest -> (
          match place extra after e.children with
          | children, true -> (H.Element { e with children } :: rest, true)
          | _ ->
              let rest', ok = place extra after rest in
              (H.Element e :: rest', ok))
      | n :: rest ->
          let rest', ok = place extra after rest in
          (n :: rest', ok)
    in
    let starts p = function
      | Some k -> String.length k >= String.length p && String.sub k 0 (String.length p) = p
      | None -> false
    in
    let put extra after html =
      if extra = [] then html
      else
        match place extra after html with
        | html, true -> html
        | _ -> fst (Refs.append_to "head" extra html)
    in
    html |> put alt (starts "og:image") |> put x (fun k -> starts "og:" k || starts "twitter:" k)

let%test "X tags come from what the page says; authored tags stay" =
  let m k c =
    meta (if String.length k > 3 && String.sub k 0 3 = "og:" then "property" else "name") k c
  in
  let head children = [ H.Element { name = "head"; attrs = []; children; self_closing = false } ] in
  let page =
    V.Map
      [
        ("socialImage", V.Map [ ("alt", V.Str "A jar") ]);
        ("social", V.Map [ ("x", V.Str "lfm_cash") ]);
      ]
  in
  let out =
    H.to_string
      (fill ~page
         (head
            [
              H.Element
                {
                  name = "title";
                  attrs = [];
                  children = [ H.Text "Sourdough &amp; you" ];
                  self_closing = false;
                };
              m "og:image" "https://x/a.jpg";
              m "og:image:width" "1200";
              m "twitter:site" "@other";
            ]))
  in
  out
  = "<head><title>Sourdough &amp; you</title><meta property=\"og:image\" \
     content=\"https://x/a.jpg\"><meta property=\"og:image:width\" content=\"1200\"><meta \
     property=\"og:image:alt\" content=\"A jar\"><meta name=\"twitter:site\" \
     content=\"@other\"><meta name=\"twitter:card\" content=\"summary_large_image\"><meta \
     name=\"twitter:title\" content=\"Sourdough &amp; you\"><meta name=\"twitter:creator\" \
     content=\"@lfm_cash\"></head>"
