open Lfm_base
open Lfm_site

(* The page concept's look, which a printable holds to once the page has a concept. *)
let printable_look ~root (briefs : Brief.page list) (p : Discover.page) =
  let read dir =
    let file = Filename.concat dir Lfm_concept.Concept.file in
    Option.map (fun text -> (file, text)) (Fs.read file)
  in
  let look =
    lazy
      (match List.find_opt (fun (b : Brief.page) -> b.dir = p.dir) briefs with
      | Some b ->
          Option.map
            (fun (c : Lfm_concept.Concept_check.summary) -> (c.colors, c.families, c.art))
            b.concept
      | None ->
          Option.map
            (fun page -> Lfm_concept.Concept_check.look ~page ?site:(Option.bind root read) ())
            (read p.dir))
  in
  fun id ->
    Option.map
      (fun (colors, families, art) ->
        {
          Lfm_printable.Build.families;
          colors;
          art =
            Option.map
              (function
                | Lfm_concept.Concept_check.Drawn -> Lfm_printable.Build.Drawn
                | Owner -> Owner
                | Licensed -> Licensed
                | Generated -> Generated
                | No_art -> No_art)
              (List.assoc_opt id art);
        })
      (Lazy.force look)

let products_stage = Stage.create ()
let product_ids = Stage.create ()

let assemble ~par ~today ~root_failed ~loaded ~(model : Model.t) ~site_shape
    ~(settings : string -> Settings.t) ~root ~briefs ~in_scope ~comps =
  let unsold = ref [] and units = ref [] in
  let products =
    Prof.stage "deliverables" (fun () ->
        if root_failed || model.findings <> [] then []
        else
          let configs = Hashtbl.create 64 in
          List.iter (fun (l : Model.page_in) -> Hashtbl.replace configs l.page.path l.config) loaded;
          (* A download folder may not be a page, a group or a name lfm keeps ("_…"). *)
          let firsts = Hashtbl.create 64 in
          List.iter
            (fun ((q : Discover.page), _) ->
              match String.split_on_char '/' q.path with
              | _ :: first :: _ -> Hashtbl.replace firsts first ()
              | _ -> ())
            model.pages;
          let paths = List.map (fun ((p : Discover.page), _) -> p.path) model.pages in
          let taken path = String.starts_with ~prefix:"_" path || Hashtbl.mem firsts path in
          (* Every kind a page sells, made once; a page out of scope only when a bundle holds
             one of its deliverables. *)
          let made = Hashtbl.create 64 in
          let of_page ((p : Discover.page), value) =
            match Hashtbl.find_opt made p.path with
            | Some r -> r
            | None ->
                let ctx =
                  {
                    Lfm_deliver.Context.dir = p.dir;
                    path = p.path;
                    config = Hashtbl.find_opt configs p.path;
                    config_file = Filename.concat p.dir "lfm.json";
                    taken;
                    copy = Some (settings (Discover.template p)).copy;
                    today;
                    base = model.base_url;
                    served = Model.served ~base_url:model.base_url ~slash:model.slash p.path;
                  }
                in
                let look = printable_look ~root briefs p in
                let make ~id (kind : Lfm_deliver.Kind.t) =
                  match kind with
                  | Printable ->
                      Lfm_printable.Sell.product ~par ~id ~site:model.site ~site_shape
                        ~components:comps ~page:value
                        ~title:
                          (Option.value ~default:"" (Lfm_deliver.Context.string ctx [ "title" ]))
                        ~look:(look id) ctx
                  | Spreadsheet -> Lfm_spreadsheet.Deliverable.product ~par ~id ctx
                  | Document -> Lfm_document.Deliverable.product ~par ~id ctx
                  | Deck -> Lfm_deck.Deliverable.product ~par ~id ctx
                  | Paper -> Lfm_paper.Deliverable.product ~par ~id ctx
                  | Book -> Lfm_book.Book.product ~par ~id ctx
                  | Bundle -> None
                in
                let build id kind =
                  let folder = Lfm_deliver.Context.folder ctx id in
                  let printable =
                    if kind = Lfm_deliver.Kind.Printable then Some (model.site, comps, look id)
                    else None
                  in
                  Stage.get_with_files products_stage folder
                    (ctx.config, p.path, paths, ctx.base, ctx.served, printable)
                  @@ fun () ->
                  (* Track the product's source tree and printable component inputs. *)
                  Stage.sources folder;
                  if kind = Lfm_deliver.Kind.Printable then
                    List.iter
                      (fun (c : Lfm_tmpl.Component.t) -> Stage.sources (Filename.dirname c.file))
                      comps;
                  Prof.tally ("deliverable " ^ Lfm_deliver.Kind.name kind) (fun () -> make ~id kind)
                in
                let ids =
                  Stage.get product_ids p.dir ctx.config (fun () -> Lfm_deliver.Context.ids ctx)
                in
                let r =
                  (ctx, List.map (fun (id, kind) -> (id, (kind, lazy (build id kind)))) ids)
                in
                Hashtbl.replace made p.path r;
                r
          in
          let force (_, product) = Lazy.force product in
          let local entries id = Option.bind (List.assoc_opt id entries) force in
          let find path id =
            List.find_map
              (fun (((q : Discover.page), _) as page) ->
                if q.path <> path then None else local (snd (of_page page)) id)
              model.pages
          in
          List.concat_map
            (fun (((p : Discover.page), _) as page) ->
              if not (in_scope p) then []
              else
                let ctx, entries = of_page page in
                let all () = List.filter_map (fun (_, entry) -> force entry) entries in
                if p.products = [] then (
                  let own = all () in
                  let bundles, loose = Products.all ~paths ~own ~find ctx in
                  unsold := loose @ !unsold;
                  own @ bundles)
                else (
                  List.iter
                    (fun id ->
                      if not (List.mem_assoc id entries) then
                        unsold :=
                          Rule.at Site_rules.structure
                            (Lfm_deliver.Context.folder ctx id)
                            (Printf.sprintf "No deliverable named %s on this page." id)
                            ~fix:
                              "Name an existing deliverables/<id> folder or a bundle from lfm.json."
                          :: !unsold)
                    p.products;
                  List.filter_map
                    (fun (id, ((kind, _) as entry)) ->
                      if not (List.mem id p.products) then None
                      else if kind <> Lfm_deliver.Kind.Bundle then (
                        match force entry with
                        | Some _ as result -> result
                        | None ->
                            unsold :=
                              Rule.at Site_rules.structure
                                (Lfm_deliver.Context.folder ctx id)
                                (Printf.sprintf "No source for %s in this folder." id)
                                ~fix:"Add the deliverable source or name a different folder."
                              :: !unsold;
                            None)
                      else
                        let bundle, held =
                          Lfm_bundle.Bundle.assemble ~all ~local:(local entries) ~find ~id ctx
                        in
                        units := held @ !units;
                        Some bundle)
                    entries))
            model.pages)
  in
  (* The bundle publishes its copies. Verify each unit once, including units
     from another page, without publishing their standalone downloads. *)
  let seen = ref products in
  let checks =
    List.concat_map
      (fun (p : Lfm_deliver.Product.t) ->
        if List.memq p !seen then []
        else (
          seen := p :: !seen;
          p.findings))
      !units
  in
  (products, !unsold @ checks, !units)
