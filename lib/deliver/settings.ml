open Lfm_base
module C = Lfm_site.Config

type sell = Page | Shops | Bundle | Free
type t = { lang : string; sell : sell; path : string option }

let value (i : Context.input) k = Option.bind i.config (fun c -> C.get c [ k ])
let string i k = match value i k with Some { value = String s; _ } -> Some s | _ -> None

let at (i : Context.input) k =
  match (value i k, i.config) with
  | Some v, _ -> C.location v.origin
  | None, Some c -> C.location c.origin
  | None, None -> Diagnostic.file ~line:1 i.config_file

let sell_name = function Page -> "page" | Shops -> "shops" | Bundle -> "bundle" | Free -> "free"

let read ~kind ~config ?(sells = [ Page; Shops; Bundle; Free ]) ?(default = Page) ?(seller = true)
    (i : Context.input) =
  let findings = ref [] in
  let add d = findings := d :: !findings in
  let key k = Printf.sprintf "deliverables.%s.%s" kind k in
  let lang = match string i "language" with Some l when l <> "" -> l | _ -> i.lang in
  let sell =
    match string i "sell" with
    | None -> default
    | Some s -> (
        match List.find_opt (fun x -> sell_name x = s) sells with
        | Some x -> x
        | None ->
            add
              (Rule.report config ~at:(at i "sell")
                 (Printf.sprintf "%s %s is not how a %s sells." (key "sell") (Text.quote s) kind)
                 ~fix:
                   (Printf.sprintf "Use %s, or leave it out (%s)."
                      (Text.list_or (List.map (fun x -> Text.quote (sell_name x)) sells))
                      (sell_name default)));
            default)
  in
  let path =
    match i.config with
    | None ->
        add
          (Rule.report config
             ~at:(Diagnostic.file ~line:1 i.config_file)
             (Printf.sprintf "deliverables/%s exists, but lfm.json has no deliverables.%s." kind
                kind)
             ~fix:
               (Printf.sprintf
                  {|Add "deliverables": {"%s": {"path": "%s"}} to lfm.json; lfm config deliverables.%s describes every key.|}
                  kind (Path.fresh ()) kind));
        None
    | Some _ when sell = Free -> (
        let bad message =
          add
            (Rule.report Deliver_rules.path ~at:(at i "path") message
               ~fix:
                 (Printf.sprintf
                    "Set %s to a short readable name such as \"%s\", and link to it from the page: \
                     everyone may download it, and search engines list it."
                    (key "path") (Path.suggest ~page:i.page kind)));
          None
        in
        match string i "path" with
        | None -> bad (Printf.sprintf "The %s is free but %s is not set." kind (key "path"))
        | Some p when not (Path.readable p) ->
            bad
              (Printf.sprintf
                 "%s %s is not a readable folder name of lowercase words joined by single hyphens."
                 (key "path") (Text.quote p))
        | Some p when i.taken (List.hd (String.split_on_char '/' p)) ->
            bad
              (Printf.sprintf "%s %s is already a page or folder of the site." (key "path")
                 (Text.quote p))
        | Some p -> Some p)
    | Some _ when sell <> Page -> None
    | Some _ -> (
        let bad message =
          add
            (Rule.report Deliver_rules.path ~at:(at i "path") message
               ~fix:
                 (Printf.sprintf
                    "Set %s to \"%s\", and point the checkout's success URL at it. Anyone who \
                     knows the path can download the files."
                    (key "path") (Path.fresh ())));
          None
        in
        match string i "path" with
        | None ->
            bad (Printf.sprintf "The %s sells on its page but %s is not set." kind (key "path"))
        | Some p when not (Path.valid p) ->
            bad
              (Printf.sprintf
                 "%s %s is not an unguessable folder name of at least %d lowercase letters, digits \
                  or single hyphens."
                 (key "path") (Text.quote p) Path.min_length)
        | Some p when i.taken p ->
            bad
              (Printf.sprintf "%s %s is already a page or folder of the site." (key "path")
                 (Text.quote p))
        | Some p -> Some p)
  in
  (match string i "offer" with
  | Some _ when sell = Free ->
      add
        (Rule.report config ~at:(at i "offer")
           (Printf.sprintf "The %s is free, but %s names an offer." kind (key "offer"))
           ~fix:
             (Printf.sprintf
                "Remove %s: a freebie has no price. Sell it on its own or in a bundle to charge \
                 for it."
                (key "offer")))
  | Some o when not (List.mem o i.offers) ->
      add
        (Rule.report config ~at:(at i "offer")
           (Printf.sprintf "%s %s names no offer in offers." (key "offer") (Text.quote o))
           ~fix:(Printf.sprintf "Use the key of the offer that sells the %s." kind))
  | _ -> ());
  (* The seller names the files' author, the start guide's footer and the shops' seller. *)
  (match i.seller with
  | Some s when String.trim s <> "" -> ()
  | _ when seller && i.config <> None ->
      add
        (Rule.report Deliver_rules.seller
           ~at:(Diagnostic.file ~line:1 i.config_file)
           (Printf.sprintf
              "lfm.json has no seller.name: the %s, its download page and the shops name no seller."
              kind)
           ~fix:
             "Ask the owner for the name they sell under and set \"seller\": {\"name\": \"…\"} in \
              lfm.json.")
  | _ -> ());
  ({ lang; sell; path }, List.rev !findings)

let papers ~kind ~config (i : Context.input) =
  let findings = ref [] in
  let papers =
    match value i "papers" with
    | Some { value = Object m; _ } ->
        List.map
          (fun (lang, (mem : C.member)) ->
            ( lang,
              match mem.v.value with
              | Array vs ->
                  List.filter_map
                    (fun (v : C.t) ->
                      match v.value with
                      | String k when Lfm_office.Paper.find k <> None -> Some k
                      | String k ->
                          findings :=
                            Rule.report config ~at:(C.location v.origin)
                              (Printf.sprintf "deliverables.%s.papers.%s names %s." kind lang
                                 (Text.quote k))
                              ~fix:"Use a4 and letter."
                            :: !findings;
                          None
                      | _ -> None)
                    vs
              | _ -> [] ))
          m
    | _ -> []
  in
  (papers, List.rev !findings)

let masters ~kind ~key ~app ~rule (i : Context.input) =
  let findings = ref [] in
  let links =
    match value i key with
    | Some { value = Object m; _ } ->
        List.filter_map
          (fun (k, (mem : C.member)) ->
            match mem.v.value with
            | String s when Google.copy_link app s <> None -> Some (k, s)
            | String _ ->
                findings :=
                  Rule.report rule ~at:(C.location mem.v.origin)
                    (Printf.sprintf "deliverables.%s.%s %s is not a %s document link." kind key
                       (Text.quote k) (Google.name app))
                    ~fix:
                      (Printf.sprintf
                         "Paste the address of the shared %s master, as its browser tab shows it."
                         (Google.name app))
                  :: !findings;
                None
            | _ -> None)
          m
    | _ -> []
  in
  (links, List.rev !findings)

let%fixture input ?(offers = []) ?(seller = Some "Acme") ?(taken = fun _ -> false) json =
  let config =
    Option.map
      (fun j -> match C.parse ~file:"lfm.json" j with Ok c -> c | Error _ -> failwith "parse")
      json
  in
  { (Context.input (Context.v ~taken "p") "deck") with config; offers; seller }

let%fixture rules ds = List.map (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule) ds

let%fixture rule () =
  let id = "test.settings-config" in
  match Rule.find (Rule_id.v id) with Some r -> r | None -> Rule.define id "Only for these tests."

let%test "settings: a free, unguessable path on the page; anything else said under its rule" =
  let cfg = rule () in
  let ok, quiet = read ~kind:"deck" ~config:cfg (input (Some {|{"path":"q7m2xk9vbp4tw8rnz5"}|})) in
  let _, none = read ~kind:"deck" ~config:cfg (input None) in
  let _, short = read ~kind:"deck" ~config:cfg (input (Some {|{"path":"abc"}|})) in
  let _, taken =
    read ~kind:"deck" ~config:cfg
      (input ~taken:(( = ) "q7m2xk9vbp4tw8rnz5") (Some {|{"path":"q7m2xk9vbp4tw8rnz5"}|}))
  in
  let shops, no_path = read ~kind:"deck" ~config:cfg (input (Some {|{"sell":"shops"}|})) in
  let _, odd =
    read ~kind:"paper" ~config:cfg ~sells:[ Page ]
      (input (Some {|{"sell":"shops","path":"q7m2xk9vbp4tw8rnz5"}|}))
  in
  let _, offer =
    read ~kind:"deck" ~config:cfg
      (input ~offers:[ "main" ] (Some {|{"offer":"pro","path":"q7m2xk9vbp4tw8rnz5"}|}))
  in
  let _, seller =
    read ~kind:"deck" ~config:cfg (input ~seller:None (Some {|{"path":"q7m2xk9vbp4tw8rnz5"}|}))
  in
  ok.path = Some "q7m2xk9vbp4tw8rnz5"
  && quiet = []
  && rules none = [ "test.settings-config" ]
  && rules short = [ "deliver.path" ]
  && rules taken = [ "deliver.path" ]
  && shops.sell = Shops && no_path = []
  && rules odd = [ "test.settings-config" ]
  && rules offer = [ "test.settings-config" ]
  && rules seller = [ "deliver.seller" ]
