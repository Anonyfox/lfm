(* File references in rendered HTML (5.4, 6.2): which attributes name files, and where a relative path
   leads. A relative path resolves from the folder of the file it is written in; the renderer marks
   component output with [Html.Origin], and [walk] carries the folder down the tree. *)
module H = Lfm_tmpl.Html

(* How a referenced file ships. *)
type kind =
  | Img  (** [<img src>]: responsive WebP variants. *)
  | Candidates  (** A [srcset]: each candidate as its own WebP at its own size. *)
  | Picture  (** A still image elsewhere (poster, style url()): one WebP at its size. *)
  | Social  (** [og:image] and the like: a file by nature, a 1200×630 JPEG. *)
  | Icon  (** [<link rel=icon>] and kin: a file by nature, kept as it is. *)
  | File  (** Anything else: downloads, media, fonts; shipped as it is. *)

let lower = String.lowercase_ascii
let has_token v tok = List.mem tok (String.split_on_char ' ' (lower v) |> List.filter (( <> ) ""))
let attr = H.Attr.get

(* The attributes of one element that name files, with how each ships. Plain [<a href>] is in the list
   only for an existing file: a missing one is a link, the link checker's business. *)
let file_attrs name attrs =
  match name with
  | "img" -> [ ("src", Img); ("srcset", Candidates) ]
  | "source" -> [ ("srcset", Candidates); ("src", File) ]
  | "video" -> [ ("poster", Picture); ("src", File) ]
  | "audio" | "track" | "embed" -> [ ("src", File) ]
  | "object" -> [ ("data", File) ]
  | "input" when Option.map lower (attr attrs "type") = Some "image" -> [ ("src", Picture) ]
  | "link" -> (
      match attr attrs "rel" with
      | Some r when has_token r "icon" || has_token r "apple-touch-icon" || has_token r "mask-icon"
        ->
          [ ("href", Icon) ]
      | Some r when has_token r "manifest" -> [ ("href", File) ]
      | _ -> [])
  | "meta" -> (
      match (Option.map lower (attr attrs "property"), Option.map lower (attr attrs "name")) with
      | Some ("og:image" | "og:image:url" | "og:image:secure_url"), _
      | _, Some ("twitter:image" | "twitter:image:src") ->
          [ ("content", Social) ]
      | Some ("og:video" | "og:video:url" | "og:video:secure_url" | "og:audio"), _ ->
          [ ("content", File) ]
      | _ -> [])
  | "a" | "area" -> [ ("href", File) ]
  | _ -> []

(* Append nodes at the end of the first element with this name. *)
let rec append_to name extra = function
  | [] -> ([], false)
  | H.Element e :: rest when e.name = name ->
      (H.Element { e with children = e.children @ extra } :: rest, true)
  | (H.Element e as n) :: rest -> (
      match append_to name extra e.children with
      | children, true -> (H.Element { e with children } :: rest, true)
      | _, false ->
          let rest', ok = append_to name extra rest in
          (n :: rest', ok))
  | n :: rest ->
      let rest', ok = append_to name extra rest in
      (n :: rest', ok)

(* A reference that names a file in the project: no scheme, not absolute, not a fragment. *)
let local u =
  let u = String.trim u in
  u <> ""
  && u.[0] <> '#'
  && u.[0] <> '/'
  && u.[0] <> '?'
  && Links.scheme u = None
  && not (String.contains u '{')

(* "img/a.jpg?v=2#x" → ("img/a.jpg", "?v=2#x"). The suffix is dropped from file names: assets are
   content-hashed, so a cache-busting query has no job left; a fragment is kept (SVG views). *)
let split u =
  let cut c s =
    match String.index_opt s c with
    | Some i -> (String.sub s 0 i, String.sub s i (String.length s - i))
    | None -> (s, "")
  in
  let path, frag = cut '#' u in
  let path, _query = cut '?' path in
  (path, frag)

(* Percent-escapes in a path ("my%20photo.jpg") name the file on disk with the bytes they stand for. *)
let unpercent s =
  if not (String.contains s '%') then s
  else
    let b = Buffer.create (String.length s) in
    let n = String.length s in
    let hex c =
      match c with
      | '0' .. '9' -> Some (Char.code c - 48)
      | 'a' .. 'f' -> Some (Char.code c - 87)
      | 'A' .. 'F' -> Some (Char.code c - 55)
      | _ -> None
    in
    let rec go i =
      if i < n then
        if s.[i] = '%' && i + 2 < n then (
          match (hex s.[i + 1], hex s.[i + 2]) with
          | Some a, Some c ->
              Buffer.add_char b (Char.chr ((a * 16) + c));
              go (i + 3)
          | _ ->
              Buffer.add_char b '%';
              go (i + 1))
        else (
          Buffer.add_char b s.[i];
          go (i + 1))
    in
    go 0;
    Buffer.contents b

(* [srcset] candidates: "a.jpg 1x, b.jpg 2x" → [("a.jpg", "1x"); ("b.jpg", "2x")], as the HTML spec
   parses them: a URL runs to whitespace (so it may hold commas, as data: URLs do) and trailing
   commas end it; descriptors run to a comma outside parentheses; any HTML whitespace separates. *)
let candidates s =
  let n = String.length s in
  let sp = Lfm_base.Text.is_space in
  let rec skip i p = if i < n && p s.[i] then skip (i + 1) p else i in
  let rec go i acc =
    let i = skip i (fun c -> sp c || c = ',') in
    if i >= n then List.rev acc
    else
      let j = skip i (fun c -> not (sp c)) in
      let url = String.sub s i (j - i) in
      if String.ends_with ~suffix:"," url then
        let rec strip u =
          if String.ends_with ~suffix:"," u then strip (String.sub u 0 (String.length u - 1)) else u
        in
        go j ((strip url, "") :: acc)
      else
        (* Descriptors: up to a comma at depth 0, words split by whitespace. *)
        let b = Buffer.create 8 and words = ref [] in
        let word () =
          if Buffer.length b > 0 then (
            words := Buffer.contents b :: !words;
            Buffer.clear b)
        in
        let rec desc k depth =
          if k >= n then k
          else
            match s.[k] with
            | ',' when depth = 0 -> k + 1
            | '(' ->
                Buffer.add_char b '(';
                desc (k + 1) (depth + 1)
            | ')' ->
                Buffer.add_char b ')';
                desc (k + 1) (max 0 (depth - 1))
            | c when sp c && depth = 0 ->
                word ();
                desc (k + 1) depth
            | c ->
                Buffer.add_char b c;
                desc (k + 1) depth
        in
        let next = desc j 0 in
        word ();
        go next ((url, String.concat " " (List.rev !words)) :: acc)
  in
  go 0 []

let join_candidates l =
  String.concat ", " (List.map (fun (u, d) -> if d = "" then u else u ^ " " ^ d) l)

(* The [url()]s of a [style] attribute, as (start, stop, url) spans of the value. *)
let style_urls s =
  let n = String.length s in
  let acc = ref [] in
  let rec go i =
    if i + 4 <= n then
      if Lfm_base.Text.at_ci s i "url(" then (
        let j = ref (i + 4) in
        while !j < n && s.[!j] = ' ' do
          incr j
        done;
        let q = if !j < n && (s.[!j] = '"' || s.[!j] = '\'') then Some s.[!j] else None in
        let start = if q = None then !j else !j + 1 in
        let stop =
          match q with
          | Some c -> ( match String.index_from_opt s start c with Some k -> k | None -> n)
          | None -> ( match String.index_from_opt s start ')' with Some k -> k | None -> n)
        in
        let url = String.trim (String.sub s start (stop - start)) in
        acc := (start, stop, url) :: !acc;
        go (stop + 1))
      else go (i + 1)
  in
  go 0;
  List.rev !acc

(* One attribute through [f]: a file attribute, each srcset candidate, each style url(). Returns the
   very same pair when nothing changed, so untouched trees are shared, not copied. *)
let map_attr ~dir ~origin ~f table ((k, v) as pair) =
  match v with
  | None -> pair
  | Some value when k = "style" ->
      let spans = style_urls value in
      if spans = [] then pair
      else
        let b = Buffer.create (String.length value) in
        let last =
          List.fold_left
            (fun pos (s, t, u) ->
              Buffer.add_string b (String.sub value pos (s - pos));
              Buffer.add_string b (f ~dir ~origin ~kind:Picture u);
              t)
            0 spans
        in
        Buffer.add_string b (String.sub value last (String.length value - last));
        let v' = Buffer.contents b in
        if v' = value then pair else (k, Some v')
  | Some value -> (
      match List.assoc_opt k table with
      | Some Candidates ->
          let cands = candidates value in
          let mapped = List.map (fun (u, d) -> (f ~dir ~origin ~kind:Candidates u, d)) cands in
          if List.for_all2 (fun (u, _) (u', _) -> u == u') cands mapped then pair
          else (k, Some (join_candidates mapped))
      | Some kind ->
          let v' = f ~dir ~origin ~kind value in
          if v' == value then pair else (k, Some v')
      | None -> pair)

(* [List.map] that returns the same list when every element maps to itself. *)
let rec map_share g = function
  | [] as l -> l
  | x :: rest as l ->
      let x' = g x and rest' = map_share g rest in
      if x' == x && rest' == rest then l else x' :: rest'

let has_style attrs = List.exists (fun (k, v) -> k = "style" && v <> None) attrs

(* Map each [Some v] attribute that names a file through [f ~kind value], walking the tree with the
   folder each node was written in, and dropping the origin marks. [style] attributes are handled
   through [f ~kind:Picture] for each url() in them. *)
let walk ~dir_of ?(el = fun ~dir:_ ~origin:_ _ attrs -> attrs)
    ~(f : dir:string -> origin:string -> kind:kind -> string -> string) ~origin nodes =
  let rec list origin nodes =
    if List.exists (function H.Origin _ -> true | _ -> false) nodes then
      List.concat_map
        (function H.Origin (o, children) -> list o children | n -> [ node origin n ])
        nodes
    else map_share (node origin) nodes
  and node origin = function
    | H.Element e as n ->
        let dir = dir_of origin in
        let attrs0 = el ~dir ~origin e.name e.attrs in
        let table = file_attrs e.name attrs0 in
        let attrs =
          if table = [] && not (has_style attrs0) then attrs0
          else map_share (map_attr ~dir ~origin ~f table) attrs0
        in
        let children = list origin e.children in
        if attrs == e.attrs && children == e.children then n
        else H.Element { e with attrs; children }
    | n -> n
  in
  list origin nodes

(* The same visit, building nothing: for collecting what a page references. *)
let iter ~dir_of ?(el = fun ~dir:_ ~origin:_ _ _ -> ())
    ~(f : dir:string -> origin:string -> kind:kind -> string -> unit) ~origin nodes =
  let f' ~dir ~origin ~kind u =
    f ~dir ~origin ~kind u;
    u
  in
  let rec list origin = List.iter (node origin)
  and node origin = function
    | H.Origin (o, children) -> list o children
    | H.Element e ->
        let dir = dir_of origin in
        el ~dir ~origin e.name e.attrs;
        let table = file_attrs e.name e.attrs in
        if table <> [] || has_style e.attrs then
          List.iter (fun a -> ignore (map_attr ~dir ~origin ~f:f' table a)) e.attrs;
        list origin e.children
    | _ -> ()
  in
  list origin nodes

let%test "srcset candidates split and join" =
  candidates "a.jpg 1x, b.jpg 2x,c.jpg" = [ ("a.jpg", "1x"); ("b.jpg", "2x"); ("c.jpg", "") ]
  && join_candidates [ ("a", "1x"); ("b", "") ] = "a 1x, b"

let%test "only project paths are local" =
  List.for_all local [ "hero.jpg"; "./a/b.png"; "../x.pdf"; "img/a b.jpg" ]
  && not
       (List.exists local
          [
            "";
            "#top";
            "/about";
            "//cdn.x/a.js";
            "https://x";
            "data:image/png;base64,AA";
            "mailto:a";
          ])

let%test "queries leave, fragments stay; percent escapes name the bytes" =
  split "a.svg?v=2#icon" = ("a.svg", "#icon")
  && split "b.jpg" = ("b.jpg", "")
  && unpercent "my%20photo.jpg" = "my photo.jpg"
  && unpercent "100%.png" = "100%.png"

let%test "style url()s, quoted or not" =
  List.map (fun (_, _, u) -> u) (style_urls "background:url( 'a.jpg' ) ,URL(b.png);x:url(\"c d\")")
  = [ "a.jpg"; "b.png"; "c d" ]

let%test "walk resolves from each node's origin and drops the marks" =
  let el name attrs children = H.Element { name; attrs; children; self_closing = false } in
  let tree =
    [
      el "img" [ ("src", Some "a.jpg") ] [];
      H.Origin
        ( "card",
          [
            el "img" [ ("src", Some "b.jpg"); ("srcset", Some "b.jpg 1x, c.jpg 2x") ] [];
            H.Origin ("", [ el "a" [ ("href", Some "d.pdf") ] [] ]);
          ] );
    ]
  in
  let seen = ref [] in
  let out =
    walk ~origin:""
      ~dir_of:(fun o -> if o = "" then "page" else "shared/" ^ o)
      ~f:(fun ~dir ~origin:_ ~kind:_ u ->
        seen := (dir ^ "/" ^ u) :: !seen;
        "X")
      tree
  in
  List.rev !seen
  = [ "page/a.jpg"; "shared/card/b.jpg"; "shared/card/b.jpg"; "shared/card/c.jpg"; "page/d.pdf" ]
  && H.to_string out = "<img src=\"X\"><img src=\"X\" srcset=\"X 1x, X 2x\"><a href=\"X\"></a>"
  && not (List.exists (function H.Origin _ -> true | _ -> false) out)

let%test "srcset candidates as the HTML spec splits them" =
  candidates "a.jpg 1x, b.jpg 2x" = [ ("a.jpg", "1x"); ("b.jpg", "2x") ]
  && candidates "data:image/svg+xml,%3Csvg%3E 1x, b.jpg\t2x"
     = [ ("data:image/svg+xml,%3Csvg%3E", "1x"); ("b.jpg", "2x") ]
  && candidates "a.jpg,b.jpg 2x" = [ ("a.jpg,b.jpg", "2x") ]
  && candidates "a.jpg, b.jpg 2x" = [ ("a.jpg", ""); ("b.jpg", "2x") ]
  && candidates "\n a.jpg\n480w,\n b.jpg 960w \n" = [ ("a.jpg", "480w"); ("b.jpg", "960w") ]
  && candidates "" = []

let%prop
    "reference parsers never raise; srcset candidates survive a round trip [budget 200ms: 500 \
     strings]" =
  Fennec_hunt_prop.forall ~count:500
    Fennec_hunt_prop.Gen.(
      map (String.concat "")
        (list_size (int_range 0 20)
           (oneof_list
              [
                "a.jpg";
                " ";
                ",";
                "1x";
                "480w";
                "\t";
                "\n";
                "data:x,y";
                "%";
                "%2";
                "%20";
                "url(";
                ")";
                "'";
                "\"";
                "(";
              ])))
    (fun s ->
      ignore (style_urls s);
      ignore (unpercent s);
      let c = candidates s in
      candidates (join_candidates c) = c)
