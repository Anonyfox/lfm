open Lfm_base
open Lfm_site

(* The page concept's look, which a printable holds to once the page has a concept. *)
let printable_look (briefs : Brief.page list) (p : Discover.page) id =
  List.find_map
    (fun (b : Brief.page) ->
      if b.dir = p.dir then
        Option.map
          (fun (c : Lfm_concept.Concept_check.summary) ->
            {
              Lfm_printable.Build.families = c.families;
              colors = c.colors;
              art =
                Option.map
                  (function
                    | Lfm_concept.Concept_check.Drawn -> Lfm_printable.Build.Drawn
                    | Owner -> Owner
                    | Licensed -> Licensed
                    | Generated -> Generated
                    | No_art -> No_art)
                  (List.assoc_opt id c.art);
            })
          b.concept
      else None)
    briefs

let products_stage = Stage.create ()
let product_ids = Stage.create ()

let assemble ~par ~today ~root_failed ~loaded ~(model : Model.t) ~site_shape
    ~(settings : string -> Settings.t) ~briefs ~in_scope ~comps =
  let unsold = ref [] in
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
                let make ~id (kind : Lfm_deliver.Kind.t) =
                  match kind with
                  | Printable ->
                      Lfm_printable.Sell.product ~par ~id ~site:model.site ~site_shape
                        ~components:comps ~page:value
                        ~title:
                          (Option.value ~default:"" (Lfm_deliver.Context.string ctx [ "title" ]))
                        ~look:(printable_look briefs p id) ctx
                  | Spreadsheet -> Lfm_spreadsheet.Deliverable.product ~par ~id ctx
                  | Document -> Lfm_document.Deliverable.product ~par ~id ctx
                  | Deck -> Lfm_deck.Deliverable.product ~par ~id ctx
                  | Paper -> Lfm_paper.Deliverable.product ~par ~id ctx
                  | Book -> Lfm_book.Book.product ~par ~id ctx
                  | Bundle -> None
                in
                (* Every product of the page by its folder: several of a kind side by side. *)
                let r =
                  ( ctx,
                    List.filter_map
                      (fun (id, kind) ->
                        let folder = Lfm_deliver.Context.folder ctx id in
                        let printable =
                          if kind = Lfm_deliver.Kind.Printable then
                            Some (model.site, comps, printable_look briefs p id)
                          else None
                        in
                        Stage.get_with_files products_stage folder
                          (ctx.config, p.path, paths, ctx.base, ctx.served, printable)
                        @@ fun () ->
                        (* Native layouts can open fonts and images directly. *)
                        Stage.sources folder;
                        if kind = Lfm_deliver.Kind.Printable then
                          List.iter
                            (fun (c : Lfm_tmpl.Component.t) ->
                              Stage.sources (Filename.dirname c.file))
                            comps;
                        Prof.tally
                          ("deliverable " ^ Lfm_deliver.Kind.name kind)
                          (fun () -> make ~id kind))
                      (Stage.get product_ids p.dir ctx.config (fun () ->
                           Lfm_deliver.Context.ids ctx)) )
                in
                Hashtbl.replace made p.path r;
                r
          in
          let find path id =
            List.find_map
              (fun (((q : Discover.page), _) as page) ->
                if q.path <> path then None
                else
                  List.find_opt (fun (t : Lfm_deliver.Product.t) -> t.id = id) (snd (of_page page)))
              model.pages
          in
          List.concat_map
            (fun (((p : Discover.page), _) as page) ->
              if not (in_scope p) then []
              else
                let ctx, own = of_page page in
                let bundles, loose = Products.all ~paths ~own ~find ctx in
                unsold := loose @ !unsold;
                own @ bundles)
            model.pages)
  in
  (products, !unsold)
