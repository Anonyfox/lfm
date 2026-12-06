(* Sharing tags assemble fills in (6.2, "What assemble also does"): og:image:alt from socialImage.alt,
   and the X tags from what the page already says. An authored tag is never replaced. *)

module V = Lfm_tmpl.Value

let field (v : V.t) path =
  let rec go v = function
    | [] -> ( match v with V.Str s when String.trim s <> "" -> Some s | _ -> None)
    | k :: rest -> (
        match v with V.Map l -> Option.bind (List.assoc_opt k l) (fun x -> go x rest) | _ -> None)
  in
  go v path

(* An X handle as X shows it: "@name". *)
let handle s =
  let s = String.trim s in
  if s = "" then None else Some (if s.[0] = '@' then s else "@" ^ s)

let starts p = function Some k -> String.starts_with ~prefix:p k | None -> false

let fill ~page html =
  let metas = Head.metas html in
  let has k = Hashtbl.mem metas k in
  let get k =
    match Hashtbl.find_opt metas k with Some c when String.trim c <> "" -> Some c | _ -> None
  in
  let first = List.find_map Fun.id in
  let when_missing k tag = if has k then [] else [ tag ] in
  let alt =
    match field page [ "socialImage"; "alt" ] with
    | Some a when has "og:image" ->
        when_missing "og:image:alt" (Head.meta "property" "og:image:alt" a)
    | _ -> []
  in
  let x = Option.bind (field page [ "social"; "x" ]) handle in
  let card = if has "og:image" || has "twitter:image" then "summary_large_image" else "summary" in
  let x_tags =
    when_missing "twitter:card" (Head.meta "name" "twitter:card" card)
    @ (match first [ get "og:title"; Head.title html; field page [ "title" ] ] with
      | Some t -> when_missing "twitter:title" (Head.meta "name" "twitter:title" t)
      | None -> [])
    @ (match first [ get "og:description"; get "description"; field page [ "description" ] ] with
      | Some d -> when_missing "twitter:description" (Head.meta "name" "twitter:description" d)
      | None -> [])
    @
    match x with
    | Some h ->
        when_missing "twitter:site" (Head.meta "name" "twitter:site" h)
        @ when_missing "twitter:creator" (Head.meta "name" "twitter:creator" h)
    | None -> []
  in
  (* og:image:alt right after the image's other details, the X tags after the last sharing tag. *)
  html
  |> Head.insert ~after:(starts "og:image") alt
  |> Head.insert ~after:(fun k -> starts "og:" k || starts "twitter:" k) x_tags

let%test "X tags come from what the page says; authored tags stay" =
  let m k c = Head.meta (if String.starts_with ~prefix:"og:" k then "property" else "name") k c in
  let head children =
    [
      Lfm_html.Html.Element
        { name = "head"; attrs = []; children; self_closing = false; at = Lfm_html.Html.nowhere };
    ]
  in
  let page =
    V.Map
      [
        ("socialImage", V.Map [ ("alt", V.Str "A jar") ]);
        ("social", V.Map [ ("x", V.Str "lfm_cash") ]);
      ]
  in
  let out =
    Lfm_html.Html.to_string
      (fill ~page
         (head
            [
              Lfm_html.Html.Element
                {
                  name = "title";
                  attrs = [];
                  children = [ Lfm_html.Html.Text "Sourdough &amp; you" ];
                  self_closing = false;
                  at = Lfm_html.Html.nowhere;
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
