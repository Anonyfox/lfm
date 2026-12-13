open Lfm_base

type package = {
  name : string;
  source : string;
  listing : Shop_listing.t option;
  files : (string * string) list;
  groups : (string * string list) list;
  images : (string * string) list;
  facts : string list;
  external_links : string list;
  notes : (string * string list) list;
  decide : string list;
}

let etsy_files = 5
let etsy_file_bytes = 20 * 1024 * 1024

type shop = {
  key : string;
  title : string;
  url : string;
  plain : bool;
  max_images : int;
  notes : string list;
}

let shops =
  [
    {
      key = "etsy";
      title = "Etsy";
      url = "https://www.etsy.com/your/shops/me/listing-editor/create";
      plain = true;
      max_images = 20;
      notes =
        [
          "Listing type: digital files, instant download. What is it: a finished product. No physical item is shipped; say so in the description.";
          "Etsy has no variations for digital files: every size and variant goes into this one listing.";
          "The first image is the product alone, without text: Etsy ranks single-product photos without overlays higher.";
          "Etsy forbids QR codes and links that send buyers off Etsy: the files must not promote another shop or site.";
          "Downloads do not open in the Etsy app, which about half of Etsy's buyers use: say in the description to download the files in a browser.";
        ];
    };
    {
      key = "gumroad";
      title = "Gumroad";
      url = "https://gumroad.com/products/new";
      plain = false;
      max_images = 8;
      notes =
        [
          "Gumroad is the merchant of record and collects VAT and sales tax. It keeps 10% plus $0.50 per sale, 30% on Discover sales.";
          "Upload the images as covers; the first one is the thumbnail.";
        ];
    };
    {
      key = "payhip";
      title = "Payhip";
      url = "https://payhip.com/product/add";
      plain = false;
      max_images = 4;
      notes = [ "Payhip remits EU and UK VAT, but payments run through your own Stripe or PayPal, so you remain the seller." ];
    };
    {
      key = "ko-fi";
      title = "Ko-fi Shop";
      url = "https://ko-fi.com/shop/settings";
      plain = false;
      max_images = 20;
      notes =
        [
          "On Ko-fi you are the seller: register for EU VAT (OSS) once cross-border EU sales pass €10,000 a year.";
          "Add the withdrawal-waiver line to the shop's terms; digital downloads lose the right of withdrawal only with the buyer's consent.";
        ];
    };
  ]
[@@ocamlformat "disable"]

let image_bytes = 1024 * 1024
let everywhere notes = List.map (fun s -> (s.key, notes)) shops

let max_images key =
  match List.find_opt (fun s -> s.key = key) shops with Some s -> s.max_images | None -> 0

let pack ~file p =
  let issues = ref [] in
  let issue message fix = issues := Rule.at Deliver_rules.shops file message ~fix :: !issues in
  List.iter
    (fun (name, bytes) ->
      if String.length bytes > etsy_file_bytes then
        issue
          (Printf.sprintf "%s is %s, over Etsy's 20 MB per file." name (Download.size (String.length bytes)))
          "Compress its images, or split the product; large PDFs also lag in note apps.")
    p.files;
  let zips =
    if List.length p.files <= etsy_files || p.groups = [] then []
    else
      List.map
        (fun (zip, names) ->
          let z = Lfm_native.Deflate.store (List.filter (fun (n, _) -> List.mem n names) p.files) in
          if String.length z > etsy_file_bytes then
            issue
              (Printf.sprintf "%s is %s, over Etsy's 20 MB per file." zip (Download.size (String.length z)))
              "Offer fewer variants, or compress the images.";
          (zip, z))
        p.groups
  in
  let etsy = if zips = [] then p.files else zips in
  if List.length etsy > etsy_files then
    issue
      (Printf.sprintf "Etsy takes %d files; the product needs %d." etsy_files (List.length etsy))
      "Offer fewer files on Etsy and sell the rest on another channel.";
  List.iter
    (fun (name, jpeg) ->
      if String.length jpeg > image_bytes then
        issue
          (Printf.sprintf "The listing image %s is %s, over the 1 MB shops take." name
             (Download.size (String.length jpeg)))
          "Report it to lfm with the product: listing images are painted to fit.")
    p.images;
  (match p.external_links with
  | first :: _ as all ->
      issue
        (Printf.sprintf "The files link to %d outside addresses, such as %s; Etsy forbids sending buyers off Etsy."
           (List.length all) first)
        "Remove shop and social links from the files; a link to a tool the product needs is fine elsewhere."
  | [] -> ());
  let b = Buffer.create 2048 in
  let line fmt = Printf.bprintf b (fmt ^^ "\n") in
  let guide (s : shop) =
    Buffer.clear b;
    let upload = if s.key = "etsy" then etsy else p.files in
    let images = List.filteri (fun i _ -> i < s.max_images) p.images in
    line "# %s: %s\n" s.title p.name;
    line "Create the listing at %s. Built by lfm compile from %s; edit the product and compile again rather than this file.\n" s.url p.source;
    line "## Files\n\nUpload these from this package's folder:\n";
    List.iter (fun (n, bytes) -> line "- [`%s`](../%s) (%s)" n n (Download.size (String.length bytes))) upload;
    line "\n## Images\n\nIn this order:\n";
    List.iter (fun (n, _) -> line "- [`images/%s`](../images/%s)" n n) images;
    (match p.listing with
    | None -> line "\n## Fields\n\nlisting.md is missing: write it, then compile again."
    | Some l ->
        line "\n## Fields\n";
        line "- **Title:** %s" l.title;
        Option.iter (fun (m, c) -> line "- **Price:** %s" (Money.show m c (Money.scale c))) l.price;
        if s.key = "etsy" && l.tags <> [] then (
          line "\n## Tags\n\nOne per box:\n";
          List.iter (line "- `%s`") l.tags);
        let facts = String.concat "\n" (List.map (fun f -> "• " ^ f) p.facts) in
        if s.plain then
          line "\n## Description\n\nPaste as plain text:\n\n```text\n%s\n\n%s\n```"
            (Shop_listing.plain l.description) facts
        else line "\n## Description\n\n%s\n\n%s" l.description facts);
    line "\n## Before you publish\n";
    if s.key = "etsy" then
      line "- %s"
        (if Option.fold ~none:false ~some:(fun (l : Shop_listing.t) -> l.ai_used) p.listing then
           "Who made it: choose \"Designed by a seller\". Etsy's rules from October 2026 ask it of items made with AI tools."
         else "Who made it: I did.");
    (* The AI use as declared, where it goes: the shop's own questions, never the text buyers read. *)
    Option.iter
      (fun (l : Shop_listing.t) ->
        if l.ai_used then
          line
            "- AI use, for the shop's own questions wherever its form asks and never the \
             description, the title or the files: text %s, images %s; %s. lfm keeps it out of \
             everything buyers read; add nothing about it yourself."
            l.ai_text l.ai_images l.ai_tools)
      p.listing;
    List.iter (line "- %s") s.notes;
    List.iter (line "- %s") (Option.value ~default:[] (List.assoc_opt s.key p.notes));
    line "- Once the listing is live, put its address into lfm.json and point the page's offer at it when the page sells through this shop.";
    ("stores/" ^ s.key ^ ".md", Buffer.contents b)
  in
  let guides = List.map guide shops in
  let readme =
    Buffer.clear b;
    line "# %s: shop packages\n" p.name;
    line "Built by `lfm compile` from `%s`. Every file and listing image is here once; each guide in `stores/` names the files and images its shop takes and every field ready to paste. This folder is never deployed; keep it out of git.\n" p.source;
    line "| Shop | Guide | Files | Images |\n| --- | --- | --- | --- |";
    List.iter
      (fun (s : shop) ->
        line "| %s | [`stores/%s.md`](stores/%s.md) | %d | %d |" s.title s.key s.key
          (List.length (if s.key = "etsy" then etsy else p.files))
          (min s.max_images (List.length p.images)))
      shops;
    line "\n## What the files hold\n";
    List.iter (line "- %s") p.facts;
    line "\n## Decide once\n";
    List.iter (line "- %s")
      ([
        "**One price everywhere.** Your page and every shop sell the same files; keep the price the same.";
        "**VAT.** Etsy, Gumroad and Payhip collect EU VAT; on your own page and Ko-fi you are the seller.";
        "**Withdrawal.** EU buyers lose the right of withdrawal on downloads only when they consent at checkout; Etsy shows that checkbox, your own checkout needs the wording in its terms.";
      ]
    @ p.decide);
    Buffer.contents b
  in
  ( p.files @ zips
    @ List.map (fun (n, j) -> ("images/" ^ n, j)) p.images
    @ guides
    @ [ ("README.md", readme) ],
    List.rev !issues )
[@@ocamlformat "disable"]

let%test
    "a package holds the files, images, a guide per shop and the README; ZIPs when Etsy needs them"
    =
  let files = List.init 6 (fun i -> (Printf.sprintf "f%d.pdf" i, "%PDF")) in
  let out, issues =
    pack ~file:"printable.html"
      {
        name = "Binder";
        source = "deliverables/printable";
        listing = None;
        files;
        groups =
          [
            ("a4.zip", [ "f0.pdf"; "f1.pdf"; "f2.pdf" ]);
            ("letter.zip", [ "f3.pdf"; "f4.pdf"; "f5.pdf" ]);
          ];
        images = [ ("01-cover.jpg", "jpeg") ];
        facts = [ "72 pages per file" ];
        external_links = [];
        notes = [ ("etsy", [ "Keep the master." ]) ];
        decide = [ "**Masters.** Keep them." ];
      }
  in
  let names = List.map fst out in
  issues = [] && List.mem "a4.zip" names && List.mem "letter.zip" names
  && List.mem "images/01-cover.jpg" names
  && List.mem "stores/etsy.md" names && List.mem "README.md" names
  && Text.contains (List.assoc "stores/etsy.md" out) "- [`a4.zip`](../a4.zip)"
  && Text.contains (List.assoc "stores/gumroad.md" out) "- [`f5.pdf`](../f5.pdf)"
  && Text.contains (List.assoc "stores/etsy.md" out) "- Who made it: I did."
  && Text.contains (List.assoc "stores/etsy.md" out) "- Keep the master."
  && (not (Text.contains (List.assoc "stores/gumroad.md" out) "Keep the master."))
  && Text.contains (List.assoc "README.md" out) "- **Masters.** Keep them."
