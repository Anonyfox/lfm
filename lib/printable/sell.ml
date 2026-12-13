open Lfm_base
module D = Lfm_deliver

type t = {
  output : (string * string) list;
  distribution : (string * string) list;
  path : string option;
  facts : string list;
  findings : Diagnostic.t list;
}

let field cfg k =
  match Option.bind cfg (fun c -> Lfm_site.Config.get c [ k ]) with
  | Some { Lfm_site.Config.value = String s; _ } -> Some s
  | _ -> None

let sell cfg =
  match field cfg "sell" with Some "shops" -> `Shops | Some "bundle" -> `Bundle | _ -> `Page

(* Every href in the documents that leaves the product: http(s) and mail links. *)
let external_links (built : Build.t) =
  let found = Hashtbl.create 8 in
  let rec walk = function
    | Html.Element { attrs; children; _ } ->
        (match List.assoc_opt "href" attrs with
        | Some (Some h) ->
            let h = Html.unescape h in
            if
              List.exists
                (fun p -> String.starts_with ~prefix:p h)
                [ "http://"; "https://"; "mailto:" ]
            then Hashtbl.replace found h ()
        | _ -> ());
        List.iter walk children
    | Html.Origin (_, kids) -> List.iter walk kids
    | _ -> ()
  in
  List.iter (fun (e : Build.edition) -> List.iter walk e.document) built.editions;
  List.sort compare (Hashtbl.fold (fun k () acc -> k :: acc) found [])

let internal_links (e : Build.edition) =
  let n = ref 0 in
  let rec walk = function
    | Html.Element { name = "a"; attrs; children; _ } ->
        (match List.assoc_opt "href" attrs with
        | Some (Some h) when String.starts_with ~prefix:"#" (Html.unescape h) -> incr n
        | _ -> ());
        List.iter walk children
    | Html.Element { children; _ } | Html.Origin (_, children) -> List.iter walk children
    | _ -> ()
  in
  List.iter walk e.document;
  !n

let facts ~lang (built : Build.t) (pdfs : Deliverable.pdf list) =
  let w = Wording.for_lang lang in
  let first = List.hd built.editions in
  let pages = List.length first.pages in
  let papers =
    List.sort_uniq compare (List.map (fun (p : Deliverable.pdf) -> p.edition.paper.label) pdfs)
  in
  let parts = List.filter_map (fun (p : Build.page) -> p.part) first.pages in
  let cut = List.length (List.filter (fun (p : Build.page) -> p.cut) first.pages) in
  let links = internal_links first in
  List.concat
    [
      [
        Wording.fill
          (Wording.fill w.pages_per_file (string_of_int pages))
          (String.concat ", " papers);
      ];
      (if parts = [] then [] else [ String.concat " · " parts ]);
      (if links = 0 then [] else [ Wording.fill w.links_checked (string_of_int links) ]);
      (if cut = 0 then [] else [ Wording.fill w.to_cut (string_of_int cut) ]);
    ]

let make ?copy ?art ~file ~dir ~lang ~config ~offer ~taken (d : Deliverable.t) =
  let none = { output = []; distribution = []; path = None; facts = []; findings = [] } in
  if d.pdfs = [] then none
  else
    let facts = facts ~lang d.built d.pdfs in
    match sell config with
    | `Bundle -> { none with facts }
    | `Page -> (
        let w = Wording.for_lang lang in
        let fresh () = D.Path.fresh () in
        let bad message =
          {
            none with
            facts;
            findings =
              [
                Rule.at D.Deliver_rules.path file message
                  ~fix:
                    (Printf.sprintf
                       "Set \"path\": \"%s\" under deliverables.printable, and point the \
                        checkout's success URL at it."
                       (fresh ()));
              ];
          }
        in
        match field config "path" with
        | None -> bad "The printable sells on its page but has no download path."
        | Some p when not (D.Path.valid p) ->
            bad
              (Printf.sprintf
                 "The download path %s is too short or not plain enough to lock the files."
                 (Text.quote p))
        | Some p when taken p ->
            bad
              (Printf.sprintf "The download path %s is already a page or folder of the site."
                 (Text.quote p))
        | Some p ->
            let files =
              List.map
                (fun (pdf : Deliverable.pdf) ->
                  {
                    D.Download.name = pdf.file;
                    label = pdf.edition.label;
                    note = (if pdf.edition.paper.digital then w.digital_note else w.print_note);
                    size = String.length pdf.bytes;
                  })
                d.pdfs
            in
            let page =
              D.Download.html
                {
                  lang;
                  heading = Wording.fill w.heading d.built.name;
                  title = d.built.name;
                  subtitle = (match d.built.version with Some v -> "Version " ^ v | None -> "");
                  about = [];
                  thanks = w.thanks;
                  links = [];
                  files;
                  keep = w.keep;
                }
            in
            {
              none with
              output =
                (p ^ "/index.html", page)
                :: List.map (fun (pdf : Deliverable.pdf) -> (p ^ "/" ^ pdf.file, pdf.bytes)) d.pdfs;
              path = Some p;
              facts;
            })
    | `Shops ->
        let listing_file = Filename.concat dir D.Shop_listing.file in
        let listing, listed =
          match Fs.read listing_file with
          | Some text ->
              let ai_art =
                match art with Some (Build.Drawn | Build.Generated) -> true | _ -> false
              in
              let l, f = D.Shop_listing.check ~lang ?copy ~ai_art ~file:listing_file ~offer text in
              (Some l, f)
          | None ->
              ( None,
                [
                  Rule.at D.Deliver_rules.listing listing_file
                    "The printable sells in shops without a listing.md."
                    ~fix:
                      "Write listing.md: Title, Description, Tags, Price and AI, as the \
                       lfm-printable skill shows.";
                ] )
        in
        let papers =
          List.sort_uniq compare
            (List.map (fun (p : Deliverable.pdf) -> p.edition.paper.key) d.pdfs)
        in
        let groups =
          List.map
            (fun key ->
              ( Printf.sprintf "%s-%s.zip" (Deliverable.slug d.built.name) key,
                List.filter_map
                  (fun (p : Deliverable.pdf) ->
                    if p.edition.paper.key = key then Some p.file else None)
                  d.pdfs ))
            papers
        in
        let files, shops =
          D.Shops.pack ~file
            {
              name = d.built.name;
              source = "deliverables/printable";
              listing;
              files = List.map (fun (p : Deliverable.pdf) -> (p.file, p.bytes)) d.pdfs;
              groups;
              images = List.map (fun (i : Listing.image) -> (i.name, i.jpeg)) d.listing;
              facts;
              external_links = external_links d.built;
              notes = [];
              decide = [];
            }
        in
        { none with distribution = files; facts; findings = listed @ shops }

let product ?par ~site ~site_shape ~components ~page ~title ~look (c : Lfm_deliver.Context.t) =
  let dir = Lfm_deliver.Context.folder c "printable" in
  if not (Sys.file_exists (Filename.concat dir Build.file)) then None
  else
    let i = Lfm_deliver.Context.input c "printable" in
    let copy = Option.value ~default:Lfm_check.Page.no_copy c.copy in
    let made =
      Deliverable.make ?par
        {
          dir;
          config = i.config;
          page;
          site;
          site_shape;
          components;
          lang = i.lang;
          title;
          seller = i.seller;
          rules = Option.map Lfm_site.Config.to_json (Lfm_deliver.Context.get c [ "rules" ]);
          copy;
          look;
        }
    in
    let sold =
      make ~copy
        ?art:(Option.bind look (fun (l : Build.look) -> l.art))
        ~file:(Filename.concat dir Build.file) ~dir ~lang:i.lang ~config:i.config ~offer:i.offer
        ~taken:i.taken made
    in
    Some
      (Lfm_deliver.Product.v c ~kind:"printable" ~name:made.built.name ?path:sold.path
         ~output:sold.output ~distribution:sold.distribution
         ~editions:
           (List.map
              (fun (e : Build.edition) -> (e.edition.label, List.length e.pages))
              made.built.editions)
         ~calls:made.built.calls (made.findings @ sold.findings))
