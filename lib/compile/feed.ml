(* Feeds (section 4): a page with "feed": true gets an Atom feed of its child pages at feed.xml
   beside it, newest updated first, and a link to it in its head. Built from the page graph like
   the sitemap; each entry is a child's title, description, URL and updated day. *)
open Lfm_base
module H = Lfm_html.Html
module V = Lfm_tmpl.Value
module Config = Lfm_site.Config
module Url = Lfm_site.Url

let field k = function V.Map m -> List.assoc_opt k m | _ -> None
let str k v = match field k v with Some (V.Str s) -> Some s | _ -> None
let wanted page = field Lfm_site.Schema.Key.feed page = Some (V.Bool true)
let children page = match field "children" page with Some (V.List l) -> l | _ -> []

(* Where the feed is served: in the page's folder. /blog/ and /blog both give /blog/feed.xml. *)
let address path =
  if String.ends_with ~suffix:"/" path then path ^ "feed.xml" else path ^ "/feed.xml"

let output_path path =
  let a = address path in
  String.sub a 1 (String.length a - 1)

let is_feed_link attrs =
  List.exists (Text.equal_ci "alternate")
    (Text.words (Option.value ~default:"" (H.Attr.get attrs "rel")))
  &&
  match Option.map String.lowercase_ascii (H.Attr.get attrs "type") with
  | Some ("application/atom+xml" | "application/rss+xml") -> true
  | _ -> false

(* The head gains the feed's link, unless the template links a feed itself. *)
let fill ~page html =
  if not (wanted page) then html
  else
    let has = ref false in
    let rec go = function
      | H.Element { name = "link"; attrs; _ } when is_feed_link attrs -> has := true
      | H.Element { children; _ } | H.Origin (_, children) | H.Verbatim (_, children) ->
          List.iter go children
      | _ -> ()
    in
    List.iter go html;
    match str "url" page with
    | Some url when not !has ->
        let base = if String.ends_with ~suffix:"/" url then url else url ^ "/" in
        Head.insert
          ~after:(fun _ -> false)
          [
            H.element "link"
              ([ ("rel", "alternate"); ("type", "application/atom+xml") ]
              @ (match str "title" page with Some t -> [ ("title", t) ] | None -> [])
              @ [ ("href", base ^ "feed.xml") ]);
          ]
          html
    | _ -> html

let stamp day = day ^ "T00:00:00Z"

(* The feed's XML. Entries without a day are left out; {!check} reports them. *)
let atom ~base page =
  let url p = Option.value ~default:"" (str "url" p) in
  let entries =
    List.filter_map (fun c -> Option.map (fun d -> (d, c)) (str "updated" c)) (children page)
    |> List.sort (fun (d1, c1) (d2, c2) ->
        match compare d2 d1 with 0 -> compare (url c1) (url c2) | n -> n)
  in
  let e = H.escape_text in
  let b = Buffer.create 2048 in
  let add = Buffer.add_string b in
  let self = Url.absolute base (address (Option.value ~default:"/" (str "path" page))) in
  add "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<feed xmlns=\"http://www.w3.org/2005/Atom\"";
  Option.iter (fun l -> add (" xml:lang=\"" ^ e l ^ "\"")) (str "language" page);
  add ">\n";
  add ("  <id>" ^ e self ^ "</id>\n");
  add ("  <title>" ^ e (Option.value ~default:"" (str "title" page)) ^ "</title>\n");
  Option.iter (fun d -> add ("  <subtitle>" ^ e d ^ "</subtitle>\n")) (str "description" page);
  add ("  <link rel=\"self\" href=\"" ^ e self ^ "\"/>\n");
  add ("  <link rel=\"alternate\" type=\"text/html\" href=\"" ^ e (url page) ^ "\"/>\n");
  (* Atom requires the feed's own updated: its newest entry's, or the page's day. *)
  (match (entries, str "updated" page) with
  | (d, _) :: _, _ | [], Some d -> add ("  <updated>" ^ stamp d ^ "</updated>\n")
  | [], None -> add "  <updated>1970-01-01T00:00:00Z</updated>\n");
  List.iter
    (fun (d, c) ->
      add "  <entry>\n";
      add ("    <id>" ^ e (url c) ^ "</id>\n");
      add ("    <title>" ^ e (Option.value ~default:"" (str "title" c)) ^ "</title>\n");
      add ("    <link rel=\"alternate\" type=\"text/html\" href=\"" ^ e (url c) ^ "\"/>\n");
      add ("    <updated>" ^ stamp d ^ "</updated>\n");
      Option.iter (fun s -> add ("    <summary>" ^ e s ^ "</summary>\n")) (str "description" c);
      add "  </entry>\n")
    entries;
  add "</feed>\n";
  Buffer.contents b

(* Each feed's output file, for the pages that ask for one; none without a base URL ({!check}). *)
let files ~base pages =
  if base = None then []
  else
    List.filter_map
      (fun (_, page) ->
        if wanted page then
          Option.map (fun path -> (output_path path, atom ~base page)) (str "path" page)
        else None)
      pages

(* A feed needs a base URL and children, and every child an updated day. Reported for the pages in
   [report]: the feed's page, or the child that lacks its day. *)
let check ~base ~report ~(loaded : Lfm_site.Model.page_in list) pages =
  let by_path = Hashtbl.create 64 in
  List.iter (fun ((p : Lfm_site.Discover.page), v) -> Hashtbl.replace by_path p.path (p, v)) pages;
  let config_of (p : Lfm_site.Discover.page) =
    List.find_map
      (fun (l : Lfm_site.Model.page_in) -> if l.page.path = p.path then Some l.config else None)
      loaded
  in
  let at_key (p : Lfm_site.Discover.page) msg fix =
    let at =
      match Option.bind (config_of p) (fun c -> Config.find c Lfm_site.Schema.Key.feed) with
      | Some c -> Config.location c.origin
      | None -> { Diagnostic.file = Filename.concat p.dir "lfm.json"; at = None }
    in
    Rule.report Base_rules.config_invalid ~at msg ~fix
  in
  List.concat_map
    (fun ((p : Lfm_site.Discover.page), v) ->
      if not (wanted v) then []
      else
        let kids = children v in
        (if not (report p) then []
         else if base = None then
           [
             at_key p "feed needs absolute URLs, and the site has no url."
               "Set url in lfm-root.json (or the page's lfm.json) to the site's https address.";
           ]
         else if kids = [] then
           [
             at_key p "feed lists this page's child pages, and it has none."
               "Remove feed, or put pages in folders below this one.";
           ]
         else [])
        @ List.filter_map
            (fun c ->
              match str "updated" c with
              | Some _ -> None
              | None ->
                  List.find_map
                    (fun ((q : Lfm_site.Discover.page), qv) ->
                      if str "path" qv = str "path" c && report q then
                        Some
                          (Rule.at Base_rules.config_invalid
                             (Filename.concat q.dir "lfm.json")
                             (Printf.sprintf
                                "This page is in the feed of %s and has no updated day."
                                (Option.value ~default:p.path (str "path" v)))
                             ~fix:
                               "Set updated in its lfm.json to the day its content last changed \
                                (YYYY-MM-DD).")
                      else None)
                    pages)
            kids)
    pages

(* ── Tests ── *)

let%fixture pv ?updated ?(feed = false) ?(kids = []) path =
  V.Map
    ([
       ("path", V.Str path); ("url", V.Str ("https://x.dev" ^ path)); ("title", V.Str ("T " ^ path));
     ]
    @ (match updated with Some d -> [ ("updated", V.Str d) ] | None -> [])
    @ (if feed then [ ("feed", V.Bool true) ] else [])
    @ [ ("children", V.List kids) ])

let%test "a feed lists children newest first, escaped, and the head links it once" =
  let kids = [ pv ~updated:"2026-01-02" "/blog/a/"; pv ~updated:"2026-03-04" "/blog/b&c/" ] in
  let page = pv ~feed:true ~kids "/blog/" in
  let xml = atom ~base:(Url.base "https://x.dev") page in
  let i s = Option.get (Text.find xml s) in
  output_path "/blog/" = "blog/feed.xml"
  && output_path "/" = "feed.xml"
  && Text.contains xml "<id>https://x.dev/blog/feed.xml</id>"
  && Text.contains xml "<updated>2026-03-04T00:00:00Z</updated>"
  && i "/blog/b&amp;c/" < i "/blog/a/"
  &&
  let head = [ H.el "head" [] ] in
  let once = fill ~page head in
  H.to_string once |> fun s ->
  Text.contains s {|href="https://x.dev/blog/feed.xml"|}
  && H.to_string (fill ~page once) = s
  && fill ~page:(pv "/x/") head == head
