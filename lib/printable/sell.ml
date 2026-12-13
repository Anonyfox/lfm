open Lfm_base
module D = Lfm_deliver

type t = {
  goods : D.Goods.t option;
  distribution : (string * string) list;
  facts : string list;
  findings : Diagnostic.t list;
}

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
          (Wording.fill w.pages_per_file (Wording.count w pages))
          (String.concat ", " papers);
      ];
      (if parts = [] then [] else [ String.concat " · " parts ]);
      (if links = 0 then [] else [ Wording.fill w.links_checked (string_of_int links) ]);
      (if cut = 0 then [] else [ Wording.fill w.to_cut (string_of_int cut) ]);
    ]

let goods ~lang ~seller (d : Deliverable.t) facts =
  let w = Wording.for_lang lang in
  let cover () =
    match d.pdfs with
    | [] -> None
    | first :: _ -> (
        match List.assoc_opt 0 first.previews with
        | Some image ->
            Some { D.Goods.image; ratio = first.edition.paper.width /. first.edition.paper.height }
        | None -> D.Goods.first_page first.bytes)
  in
  D.Goods.v ~name:d.built.name ?version:d.built.version ?byline:seller ~thanks:w.thanks ~facts
    ~cover
    ~images:
      (List.map (fun (i : Listing.image) -> { D.Painted.name = i.name; jpeg = i.jpeg }) d.listing)
    ~summary:(String.concat ". " facts)
    (List.map
       (fun (pdf : Deliverable.pdf) ->
         {
           D.Goods.name = pdf.file;
           bytes = pdf.bytes;
           label = pdf.edition.label;
           note = (if pdf.edition.paper.digital then w.digital_note else w.print_note);
         })
       d.pdfs)

let make ?copy ?art ?seller ~file ~dir ~lang ~offer ~(settings : D.Settings.t) (d : Deliverable.t) =
  let none = { goods = None; distribution = []; facts = []; findings = [] } in
  if d.pdfs = [] then none
  else
    let facts = facts ~lang d.built d.pdfs in
    let goods = Some (goods ~lang ~seller d facts) in
    match settings.sell with
    | Page | Bundle | Free -> { none with goods; facts }
    | Shops ->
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
        { goods; distribution = files; facts; findings = listed @ shops }

let product ?par ?(id = "printable") ~site ~site_shape ~components ~page ~title ~look
    (c : Lfm_deliver.Context.t) =
  let dir = Lfm_deliver.Context.folder c id in
  if not (Sys.file_exists (Filename.concat dir Build.file)) then None
  else
    let i = Lfm_deliver.Context.input c id in
    let copy = Option.value ~default:Lfm_check.Page.no_copy c.copy in
    let settings, problems =
      Lfm_deliver.Settings.read ~kind:"printable" ~config:Printable_rules.config i
    in
    let made =
      Deliverable.make ?par
        {
          dir;
          config = i.config;
          page;
          site;
          site_shape;
          components;
          lang = settings.lang;
          title;
          seller = i.seller;
          rules = Option.map Lfm_site.Config.to_json (Lfm_deliver.Context.get c [ "rules" ]);
          copy;
          look;
          pictured = i.pictured;
        }
    in
    let sold =
      make ~copy ?seller:i.seller
        ?art:(Option.bind look (fun (l : Build.look) -> l.art))
        ~file:(Filename.concat dir Build.file) ~dir ~lang:settings.lang ~offer:i.offer ~settings
        made
    in
    Some
      (Lfm_deliver.Product.v c ~id ~kind:"printable" ~name:made.built.name ~settings
         ?goods:sold.goods ~distribution:sold.distribution
         ~editions:
           (List.map
              (fun (e : Build.edition) -> (e.edition.label, List.length e.pages))
              made.built.editions)
         ~calls:made.built.calls
         (problems @ made.findings @ sold.findings))
