(* Extra facts the command needs to present a whole verdict. Keep display decisions,
   paths relative to the caller, and the release gate in the command. Never unmarshal a peer. *)
open Lfm_base
module C = Lfm_compile.Compile
module B = Lfm_compile.Build
module Brief = Lfm_compile.Brief

let encode (s : C.summary) : Json.t =
  let opt f = function None -> `Null | Some a -> f a in
  let str s = `String s and int n = `Int n in
  let strings l = `List (List.map str l) in
  let product (d : B.deliverable) =
    `List
      [
        str (Lfm_deliver.Kind.name d.kind);
        str d.name;
        str d.page;
        `Assoc (List.map (fun (k, v) -> (k, int v)) d.editions);
        opt str d.folder;
        opt str d.public;
        opt str d.step;
        `Bool d.stores;
        strings d.owner;
      ]
  in
  let brief (b : C.brief) =
    `List [ `Bool b.in_site; `Bool b.stores_only; `Bool b.empty; str b.progress; b.data ]
  in
  let metrics (m : Lfm_native.Style.metrics) =
    `List (List.map (fun x -> `Float x) [ m.fcp; m.lcp; m.si; m.tbt; m.tti; m.cls ])
  in
  let page (p : Lfm_check.Site.page) =
    let l = p.scores in
    `List
      [
        str p.name;
        int p.reasons;
        opt int l.performance;
        opt int l.accessibility;
        opt int l.best_practices;
        opt int l.seo;
        opt metrics l.metrics;
      ]
  in
  `Assoc
    [
      ("published", strings s.published);
      ("encoded", int s.encoded);
      ("seconds", `Float s.encode_seconds);
      ("hinted", int s.hinted);
      ("sized", int s.sized);
      ("critical", int s.critical);
      ("tagged", int s.tagged);
      ("feeds", int s.feeds);
      ("products", `List (List.map product s.deliverables));
      ("briefs", `List (List.map brief s.briefs));
      ("scores", `List (List.map page s.pages_seen));
      ( "files",
        `List
          (List.map
             (fun (dir, files) ->
               `List
                 [
                   str dir;
                   `List
                     (List.map
                        (fun (f : C.file) -> `List [ str f.name; int f.bytes; str f.sha256 ])
                        files);
                 ])
             s.files) );
    ]

exception Invalid

let decode (v : Verdict.t) (json : Json.t) =
  let str = function `String s -> s | _ -> raise Invalid in
  let int = function `Int n -> n | _ -> raise Invalid in
  let num = function `Float x -> x | `Int n -> float n | _ -> raise Invalid in
  let opt f = function `Null -> None | x -> Some (f x) in
  let list f = function `List xs -> List.map f xs | _ -> raise Invalid in
  let product = function
    | `List
        [
          `String kind;
          `String name;
          `String page;
          `Assoc editions;
          folder;
          public;
          step;
          `Bool stores;
          owner;
        ] ->
        {
          B.kind = (match Lfm_deliver.Kind.of_name kind with Some k -> k | None -> raise Invalid);
          name;
          page;
          editions = List.map (fun (k, x) -> (k, int x)) editions;
          folder = opt str folder;
          public = opt str public;
          step = opt str step;
          stores;
          owner = list str owner;
        }
    | _ -> raise Invalid
  in
  let brief = function
    | `List
        [ `Bool in_site; `Bool stores_only; `Bool empty; `String progress; (`Assoc fields as data) ]
      ->
        let phase =
          match str (List.assoc "phase" fields) with
          | "research" -> Brief.Research
          | "design" -> Design
          | "implementation" -> Implementation
          | "built" -> Built
          | _ -> raise Invalid
        in
        {
          C.path = str (List.assoc "page" fields);
          phase;
          in_site;
          stores_only;
          empty;
          progress;
          data;
        }
    | _ -> raise Invalid
  in
  let metrics l =
    match list num l with
    | [ fcp; lcp; si; tbt; tti; cls ] -> { Lfm_native.Style.fcp; lcp; si; tbt; tti; cls }
    | _ -> raise Invalid
  in
  let page = function
    | `List [ `String name; `Int reasons; a; b; c; d; m ] ->
        {
          Lfm_check.Site.name;
          reasons;
          scores =
            {
              Lfm_check.Lighthouse.none with
              performance = opt int a;
              accessibility = opt int b;
              best_practices = opt int c;
              seo = opt int d;
              metrics = opt metrics m;
            };
        }
    | _ -> raise Invalid
  in
  try
    let field k = match json with `Assoc l -> List.assoc k l | _ -> raise Invalid in
    Some
      {
        C.pages = v.pages;
        findings = v.findings;
        published = list str (field "published");
        encoded = int (field "encoded");
        encode_seconds = num (field "seconds");
        hinted = int (field "hinted");
        sized = int (field "sized");
        critical = int (field "critical");
        tagged = int (field "tagged");
        feeds = int (field "feeds");
        deliverables = list product (field "products");
        briefs = list brief (field "briefs");
        pages_seen = list page (field "scores");
        scored = [];
        files =
          list
            (function
              | `List [ dir; files ] ->
                  ( str dir,
                    list
                      (function
                        | `List [ name; bytes; sha256 ] ->
                            { C.name = str name; bytes = int bytes; sha256 = str sha256 }
                        | _ -> raise Invalid)
                      files )
              | _ -> raise Invalid)
            (field "files");
      }
  with Invalid | Not_found -> None

let%test "peer product kinds round-trip by exact wire name, never by folder ID" =
  let product kind =
    {
      B.kind;
      name = "A";
      page = "/";
      editions = [ ("one", 1) ];
      folder = None;
      public = None;
      step = None;
      stores = true;
      owner = [];
    }
  in
  let v : Verdict.t =
    {
      digest = "d";
      pages = 0;
      ms = 0.;
      time = 0.;
      published = false;
      scores = [];
      findings = [];
      next = "";
      progress = "";
      unfinished = "";
    }
  in
  let summary =
    {
      C.no_work with
      deliverables = List.map product Lfm_deliver.Kind.all;
      files = [ ("/s/_output", [ { C.name = "index.html"; bytes = 3; sha256 = "ab" } ]) ];
    }
  in
  let json = encode summary in
  decode v json = Some summary
  &&
  match json with
  | `Assoc fields -> (
      match List.assoc "products" fields with
      | `List (`List (`String "book" :: rest) :: others) ->
          let bad = `List (`List (`String "book-sample" :: rest) :: others) in
          decode v (`Assoc (("products", bad) :: List.remove_assoc "products" fields)) = None
      | _ -> false)
  | _ -> false
