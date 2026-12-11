(* The jsonld family: the page's one JSON-LD block, expanded offline (Ld), and what its graph says:
   identities, references, dates, the page's own node, and FAQ answers the visitor can read.
   Invalid JSON is html.json's; handwritten blocks in a template are reported where lfm renders. *)
open Lfm_base

let block =
  Rule.define "jsonld.block" "Structured data comes from one JSON-LD block, made from config."
    ~help:
      "Errors for a handwritten <script type=\"application/ld+json\"> in a template and for more \
       than one JSON-LD block on a page. Scattered blocks drift from the config and contradict \
       each other in search results. Declare structured data under jsonld in lfm.json (its strings \
       are templates), using @graph for several entities, and delete the handwritten scripts."

let structure =
  Rule.define "jsonld.structure" "The JSON-LD block is valid JSON-LD."
    ~help:
      "Errors when the block is not an object or array, exceeds depth 128 or 100,000 values, or \
       breaks JSON-LD's rules: an @id or @type that is not a string, a value object with other \
       keys, a context that redefines a keyword. Search engines ignore structured data they cannot \
       process, so rich results and assistant answers lose these facts. Fix the reported keyword \
       or nesting in jsonld in lfm.json; valid JSON can still be invalid JSON-LD."

let context =
  Rule.define "jsonld.context" ~severity:Severity.Warning
    "The JSON-LD block uses contexts and features lfm can verify offline."
    ~help:
      "Warns when the block uses a remote @context other than Schema.org's, which lfm bundles, or \
       a JSON-LD feature its offline expansion does not cover (scoped contexts, @reverse, @nest, \
       @included, language and index maps). Builds never fetch contexts, so nothing was verified. \
       Use https://schema.org and plain properties, or inline the context."

let dropped =
  Rule.define "jsonld.dropped" ~severity:Severity.Warning
    "Every JSON-LD property is defined, and the block holds node data."
    ~help:
      "Warns for properties no @context or @vocab defines, which JSON-LD processors drop, and for \
       a block that expands to nothing. Search engines never see those facts. Set \"@context\": \
       \"https://schema.org\" and check each property's spelling."

let graph =
  Rule.define "jsonld.graph" ~severity:Severity.Warning
    "The page's and publisher's identities, references and dates agree."
    ~help:
      "Warns for more than one Organization, WebSite or WebPage, an inline publisher, seller, \
       provider or brand owner that should be a reference, a reference to another Organization, \
       invalid or reversed datePublished and dateModified, and a WebPage whose @id is not the \
       canonical URL, whose isPartOf misses the WebSite or whose inLanguage differs from the \
       page's. Conflicting descriptions blur which entity stands behind the page. Describe each \
       entity once with an @id and reference it."

let identity =
  Rule.define "jsonld.identity" ~severity:Severity.Warning
    "Organization identities agree, and references resolve."
    ~help:
      "Warns when one Organization @id is described with different name, url, logo or sameAs, when \
       a publisher, seller, provider or author references an @id the page does not define, and \
       when an inline publisher has no name. Conflicting identities can attach the page to the \
       wrong entity. Define each referenced node on the page and keep its fields the same."

let faq =
  Rule.define "jsonld.faq" ~severity:Severity.Warning
    "FAQ questions and answers in the JSON-LD are visible on the page."
    ~help:
      "Warns when a FAQPage question or its accepted answer does not appear in the page's visible \
       text. Search engines expect marked-up answers to be there for readers, and drop or penalise \
       those that are not. Render the same questions and answers in both places."

let rules = [ block; structure; context; dropped; graph; identity; faq ]

(* ── The page's blocks, expanded ── *)

let is_block d i =
  (not (Dom.foreign d i))
  && Dom.name d i = "script"
  && (not (Dom.in_template d i))
  && Text.equal_ci
       (String.trim (Option.value ~default:"" (Dom.attr d i "type")))
       "application/ld+json"

type node = {
  value : Json.t;
  el : int;  (** The block it is in. *)
  publisher : bool;
  related : bool;  (** Reached through parentOrganization, brand, member and the like. *)
  standalone : bool;  (** Top-level in the block, or in its top [@graph]. *)
  linked_page : bool;  (** Reached through hasPart or itemListElement. *)
}

type facts = { blocks : (int * Json.t list * Ld.finding list) list; nodes : node list }

let related_props =
  [
    "parentOrganization";
    "subOrganization";
    "memberOf";
    "member";
    "affiliation";
    "funder";
    "sponsor";
    "brand";
    "manufacturer";
    "department";
  ]

let schema name = [ "http://schema.org/" ^ name; "https://schema.org/" ^ name ]
let is_prop key names = List.exists (fun n -> List.mem key (schema n)) names

let analyse c =
  let d = Ctx.dom c in
  let base = Some (Href.href (Ctx.base c)) in
  let blocks =
    List.filter_map
      (fun i ->
        if not (is_block d i) then None
        else
          match Json.of_string (Dom.raw d i) with
          | Error _ -> None
          | Ok j ->
              let nodes, findings = Ld.run ~base j in
              Some (i, nodes, findings))
      (List.init (Dom.length d) Fun.id)
  in
  let nodes = ref [] in
  let rec visit el ~publisher ~related ~standalone ~linked_page (v : Json.t) =
    match v with
    | `List l -> List.iter (visit el ~publisher ~related ~standalone ~linked_page) l
    | `Assoc m when not (List.mem_assoc "@value" m) ->
        nodes := { value = v; el; publisher; related; standalone; linked_page } :: !nodes;
        List.iter
          (fun (k, child) ->
            if k <> "@type" && k <> "@id" then
              visit el ~publisher:(is_prop k [ "publisher" ])
                ~related:(related || is_prop k related_props)
                ~standalone:(standalone && k = "@graph")
                ~linked_page:(linked_page || is_prop k [ "hasPart"; "itemListElement" ])
                child)
          (List.sort compare m)
    | _ -> ()
  in
  List.iter
    (fun (el, ns, _) ->
      List.iter (visit el ~publisher:false ~related:false ~standalone:true ~linked_page:false) ns)
    blocks;
  { blocks; nodes = List.rev !nodes }

let fact = Ctx.Fact.v "jsonld" analyse

let expanded c =
  List.map
    (fun (el, nodes, findings) ->
      ( el,
        nodes,
        not
          (List.exists
             (function Ld.Context _ | Ld.Structure _ -> true | Ld.Dropped _ -> false)
             findings) ))
    (Ctx.Fact.get c fact).blocks

(* ── Helpers over expanded nodes ── *)

let organization_types =
  String.split_on_char ' '
    "AccountingService AdultEntertainment Airline AmusementPark AnimalShelter ArchiveOrganization \
     ArtGallery Attorney Audiology AutoBodyShop AutoDealer AutoPartsStore AutoRental AutoRepair \
     AutoWash AutomatedTeller AutomotiveBusiness Bakery BankOrCreditUnion BarOrPub BeautySalon \
     BedAndBreakfast BikeStore BookStore BowlingAlley Brewery CafeOrCoffeeShop Campground Casino \
     ChildCare ClothingStore CollegeOrUniversity ComedyClub CommunityHealth ComputerStore \
     Consortium ConvenienceStore Cooperative Corporation CovidTestingFacility DanceGroup DaySpa \
     Dentist DepartmentStore Dermatology DiagnosticLab DietNutrition Distillery \
     DryCleaningOrLaundry EducationalOrganization Electrician ElectronicsStore ElementarySchool \
     Emergency EmergencyService EmploymentAgency EntertainmentBusiness ExerciseGym \
     FastFoodRestaurant FinancialService FireStation Florist FoodEstablishment FundingAgency \
     FundingScheme FurnitureStore GardenStore GasStation GeneralContractor Geriatric GolfCourse \
     GovernmentOffice GovernmentOrganization GroceryStore Gynecologic HVACBusiness HairSalon \
     HardwareStore HealthAndBeautyBusiness HealthClub HighSchool HobbyShop \
     HomeAndConstructionBusiness HomeGoodsStore Hospital Hostel Hotel HousePainter IceCreamShop \
     IndividualPhysician InsuranceAgency InternetCafe JewelryStore LegalService Library \
     LibrarySystem LiquorStore LocalBusiness Locksmith LodgingBusiness MedicalBusiness \
     MedicalClinic MedicalOrganization MensClothingStore MiddleSchool Midwifery MobilePhoneStore \
     Motel MotorcycleDealer MotorcycleRepair MovieRentalStore MovieTheater MovingCompany \
     MusicGroup MusicStore NGO NailSalon NewsMediaOrganization NightClub Notary Nursing Obstetric \
     OfficeEquipmentStore Oncologic OnlineBusiness OnlineMarketplace OnlineStore Ophthalmology \
     Optician Optometric Organization Otolaryngologic OutletStore PawnShop Pediatric \
     PerformingGroup PetStore Pharmacy Physician PhysiciansOffice Physiotherapy PlasticSurgery \
     Plumber Podiatric PoliceStation PoliticalParty PostOffice Preschool PrimaryCare \
     ProfessionalService Project Psychiatric PublicHealth PublicSwimmingPool RadioStation \
     RealEstateAgent RecyclingCenter ResearchOrganization ResearchProject Resort Restaurant \
     RoofingContractor School SearchRescueOrganization SelfStorage ShoeStore ShoppingCenter \
     SkiResort SportingGoodsStore SportsActivityLocation SportsClub SportsOrganization SportsTeam \
     StadiumOrArena Store TattooParlor TelevisionStation TennisComplex TheaterGroup TireShop \
     TouristInformationCenter ToyStore TravelAgency VacationRental VeterinaryCare WholesaleStore \
     Winery WorkersUnion"

let is_org v = Ld.has_type v organization_types
let fields = function `Assoc m -> m | _ -> []

(* A reference: an object with nothing but an @id. *)
let reference = function `Assoc [ ("@id", `String id) ] -> Some id | _ -> None

(* An ISO 8601 calendar date or date-time, as a sortable instant; date-only keeps its day. *)
let calendar s =
  let n = String.length s in
  let digits a b = String.for_all (fun c -> c >= '0' && c <= '9') (String.sub s a b) in
  let int a b = int_of_string (String.sub s a b) in
  if n < 10 || s.[4] <> '-' || s.[7] <> '-' || not (digits 0 4 && digits 5 2 && digits 8 2) then
    None
  else
    let y = int 0 4 and mo = int 5 2 and dd = int 8 2 in
    let leap = (y mod 4 = 0 && y mod 100 <> 0) || y mod 400 = 0 in
    let days_in = [| 31; (if leap then 29 else 28); 31; 30; 31; 30; 31; 31; 30; 31; 30; 31 |] in
    if mo < 1 || mo > 12 || dd < 1 || dd > days_in.(mo - 1) then None
    else
      (* Days since 1970 by Howard Hinnant's civil algorithm. *)
      let days =
        let y = if mo <= 2 then y - 1 else y in
        let era = (if y >= 0 then y else y - 399) / 400 in
        let yoe = y - (era * 400) in
        let mp = (mo + 9) mod 12 in
        let doy = (((153 * mp) + 2) / 5) + dd - 1 in
        let doe = (yoe * 365) + (yoe / 4) - (yoe / 100) + doy in
        (era * 146097) + doe - 719468
      in
      let at secs = Some (String.sub s 0 10, (float days *. 86400.) +. secs) in
      if n = 10 then at 0.
      else if s.[10] <> 'T' || n < 16 || s.[13] <> ':' || not (digits 11 2 && digits 14 2) then None
      else
        let h = int 11 2 and mi = int 14 2 in
        let rest = String.sub s 16 (n - 16) in
        let sec, rest =
          if String.length rest >= 3 && rest.[0] = ':' && digits 17 2 then
            let r = String.sub rest 3 (String.length rest - 3) in
            let r =
              if String.length r > 0 && r.[0] = '.' then (
                let k = ref 1 in
                while !k < String.length r && r.[!k] >= '0' && r.[!k] <= '9' do
                  incr k
                done;
                String.sub r !k (String.length r - !k))
              else r
            in
            (int 17 2, r)
          else (0, rest)
        in
        let zone =
          match rest with
          | "" | "Z" -> Some 0
          | z when String.length z >= 5 && (z.[0] = '+' || z.[0] = '-') ->
              let z' =
                String.sub z 1 (String.length z - 1) |> String.split_on_char ':' |> String.concat ""
              in
              if String.length z' = 4 && String.for_all (fun c -> c >= '0' && c <= '9') z' then
                let off =
                  (int_of_string (String.sub z' 0 2) * 60) + int_of_string (String.sub z' 2 2)
                in
                Some (if z.[0] = '+' then off else -off)
              else None
          | _ -> None
        in
        if h > 23 || mi > 59 || sec > 60 then None
        else Option.bind zone (fun off -> at (float ((h * 3600) + (mi * 60) + sec - (off * 60))))

(* ── Tokens for FAQ matching ── *)

let tokens s =
  let s = Utf8.lowercase s in
  let b = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      if (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || Char.code c >= 128 then
        Buffer.add_char b c
      else Buffer.add_char b ' ')
    s;
  List.filter (( <> ) "") (String.split_on_char ' ' (Buffer.contents b))

(* [want] appears in [page] in order, with at most [extras] other words between its first and last. *)
let matches page want extras =
  let page = Array.of_list page and want = Array.of_list want in
  let n = Array.length page and m = Array.length want in
  m > 0 && m <= n
  &&
  let found = ref false and start = ref 0 in
  while (not !found) && !start <= n - m do
    if page.(!start) = want.(0) then begin
      let pos = ref (!start + 1) and matched = ref 1 and stop = ref false in
      while (not !stop) && !pos < n && !matched < m do
        if page.(!pos) = want.(!matched) then (
          incr pos;
          incr matched)
        else if !pos - !start - !matched = extras then stop := true
        else incr pos
      done;
      if !matched = m then found := true
    end;
    incr start
  done;
  !found

type fields = { name : string; url : string; logo : string; same_as : string }

(* How an Organization node describes itself: each field's values, sorted, one per line. *)
let describe value =
  let field k =
    String.concat "\n" (List.sort_uniq compare (List.map Json.to_string (Ld.values value k)))
  in
  { name = field "name"; url = field "url"; logo = field "logo"; same_as = field "sameAs" }

(* Two descriptions of one Organization disagree where both say something different. *)
let conflict a b =
  let differ x y = x <> "" && y <> "" && x <> y in
  differ a.name b.name || differ a.url b.url || differ a.logo b.logo || differ a.same_as b.same_as

(* What one description adds to another. *)
let merge a b =
  let pick x y = if x = "" then y else x in
  {
    name = pick a.name b.name;
    url = pick a.url b.url;
    logo = pick a.logo b.logo;
    same_as = pick a.same_as b.same_as;
  }

(* What the site rules compare across pages: each Organization and WebSite with an @id, in order. *)
let identities c =
  List.filter_map
    (fun n ->
      match Ld.id n.value with
      | Some id when not (String.starts_with ~prefix:"_:" id) ->
          if is_org n.value then Some (`Organization (describe n.value), id, n.el)
          else if Ld.has_type n.value [ "WebSite" ] then Some (`Website, id, n.el)
          else None
      | _ -> None)
    (Ctx.Fact.get c fact).nodes

let page_types =
  [
    "AboutPage";
    "CheckoutPage";
    "CollectionPage";
    "ContactPage";
    "FAQPage";
    "ImageGallery";
    "ItemPage";
    "MediaGallery";
    "MedicalWebPage";
    "ProfilePage";
    "QAPage";
    "RealEstateListing";
    "SearchResultsPage";
    "VideoGallery";
    "WebPage";
    "Article";
    "BlogPosting";
  ]

(* Each dateModified the page's own document states (WebPage, Article and kin): what sitemap lastmod
   must agree with. *)
let modified c =
  List.concat_map
    (fun n ->
      if Ld.has_type n.value page_types then
        List.map
          (fun v -> (Option.value ~default:"" (Ld.text v), n.el))
          (Ld.values n.value "dateModified")
      else [])
    (Ctx.Fact.get c fact).nodes

(* ── The checks ── *)

let structure_check =
  Check.page "jsonld.structure"
    ~media:
      (Check.Screen "search engines, social cards and structured data read the page that sells it")
    [ block; structure; context; dropped ] (fun c ->
      let d = Ctx.dom c in
      let f = Ctx.Fact.get c fact in
      (match List.filter (is_block d) (List.init (Dom.length d) Fun.id) with
      | _ :: second :: _ as all ->
          Ctx.report c block ~el:second
            (Printf.sprintf "The page has %d JSON-LD blocks; one carries all its structured data."
               (List.length all))
            ~fix:
              "Put every entity in jsonld in lfm.json, under @graph, and delete the other blocks."
      | _ -> ());
      List.iter
        (fun (el, _, findings) ->
          List.iter
            (function
              | Ld.Structure m ->
                  Ctx.report c structure ~el ("Invalid JSON-LD: " ^ m)
                    ~fix:"Fix the keyword or nesting in jsonld in lfm.json."
              | Context m ->
                  Ctx.report c context ~el m
                    ~fix:"Use \"@context\": \"https://schema.org\", or inline the context's terms."
              | Dropped m ->
                  Ctx.report c dropped ~el m
                    ~fix:
                      "Set \"@context\": \"https://schema.org\" and check the property's spelling.")
            findings)
        f.blocks)

(* Nodes sharing an @id are one entity: their properties merge. *)
let merged nodes =
  let order = ref [] and by_id = Hashtbl.create 8 in
  List.iter
    (fun n ->
      match Ld.id n.value with
      | Some id when List.length (fields n.value) = 1 -> ignore id
      | Some id when not (String.starts_with ~prefix:"_:" id) -> (
          match Hashtbl.find_opt by_id id with
          | Some (m : node) ->
              let combined =
                List.fold_left
                  (fun acc (k, v) ->
                    match (List.assoc_opt k acc, v) with
                    | Some (`List old), `List l when k <> "@id" ->
                        (k, `List (old @ l)) :: List.remove_assoc k acc
                    | None, _ -> acc @ [ (k, v) ]
                    | _ -> acc)
                  (fields m.value) (fields n.value)
              in
              Hashtbl.replace by_id id
                {
                  m with
                  value = `Assoc combined;
                  publisher = m.publisher || n.publisher;
                  standalone = m.standalone || n.standalone;
                  linked_page = m.linked_page && n.linked_page;
                  related = m.related && n.related;
                }
          | None ->
              Hashtbl.replace by_id id n;
              order := `Id id :: !order)
      | _ -> order := `Node n :: !order)
    nodes;
  List.rev_map (function `Id id -> Hashtbl.find by_id id | `Node n -> n) !order

let canonical c =
  let d = Ctx.dom c in
  let base = Ctx.url c in
  List.find_map
    (fun i ->
      if
        (not (Dom.foreign d i))
        && Dom.name d i = "link"
        && List.exists (Text.equal_ci "canonical")
             (Text.words (Option.value ~default:"" (Dom.attr d i "rel")))
      then
        Option.bind (Dom.attr d i "href") (fun h ->
            Result.to_option
              (match base with
              | Some b -> Href.parse ~base:b (String.trim h)
              | None -> Href.parse (String.trim h)))
      else None)
    (List.init (Dom.length d) Fun.id)

(* Two language tags name the same language, and at most one names a region. *)
let same_language a b =
  let a = String.lowercase_ascii a and b = String.lowercase_ascii b in
  let split t =
    match String.index_opt t '-' with
    | Some k -> (String.sub t 0 k, String.sub t (k + 1) (String.length t - k - 1))
    | None -> (t, "")
  in
  let region sub =
    let rec go = function
      | [] -> false
      | p :: _ when String.length p = 1 -> false
      | p :: rest ->
          (String.length p = 2 && String.for_all (fun c -> c >= 'a' && c <= 'z') p)
          || (String.length p = 3 && String.for_all (fun c -> c >= '0' && c <= '9') p)
          || go rest
    in
    go (String.split_on_char '-' sub)
  in
  let x, xs = split a and y, ys = split b in
  a = b || (x = y && ((not (region xs)) || not (region ys)))

let graph_check =
  Check.page "jsonld.graph"
    ~media:
      (Check.Screen "search engines, social cards and structured data read the page that sells it")
    [ graph; identity ] (fun c ->
      let f = Ctx.Fact.get c fact in
      if f.nodes <> [] then begin
        let warn rule (n : node) m fix = Ctx.report c rule ~el:n.el m ~fix in
        let nodes = merged f.nodes in
        let ids = Hashtbl.create 8 in
        List.iter (fun n -> Option.iter (fun id -> Hashtbl.replace ids id n) (Ld.id n.value)) nodes;
        let related_ids = Hashtbl.create 4 in
        List.iter
          (fun n ->
            if n.related then
              Option.iter (fun id -> Hashtbl.replace related_ids id ()) (Ld.id n.value))
          f.nodes;
        let orgs =
          List.filter
            (fun n ->
              (n.standalone || n.publisher) && (not n.related)
              && (match Ld.id n.value with
                | Some id -> not (Hashtbl.mem related_ids id)
                | None -> true)
              && is_org n.value)
            nodes
        in
        let sites = List.filter (fun n -> Ld.has_type n.value [ "WebSite" ]) nodes in
        let pages =
          List.filter (fun n -> (not n.linked_page) && Ld.has_type n.value [ "WebPage" ]) nodes
        in
        List.iter
          (fun (name, group) ->
            match group with
            | _ :: second :: _ ->
                warn graph second
                  (Printf.sprintf "The structured data describes %d %s nodes." (List.length group)
                     name)
                  (Printf.sprintf "Describe one %s with an @id, and reference it." name)
            | _ -> ())
          [ ("Organization", orgs); ("WebPage", pages); ("WebSite", sites) ];
        let check_org n key (obj : Json.t) =
          List.iter
            (fun r ->
              let id = Ld.id r in
              if
                is_org r
                || List.length (fields r) > 1
                   &&
                   match id with
                   | Some id -> (
                       match Hashtbl.find_opt ids id with Some m -> m.standalone | None -> false)
                   | None -> false
              then
                warn graph n
                  (key ^ " describes an entity inline.")
                  "Describe it once with an @id, and reference that @id."
              else
                match (reference r, orgs) with
                | Some id, [ org ]
                  when (match Hashtbl.find_opt ids id with
                         | Some m -> is_org m.value
                         | None -> false)
                       && Ld.id org.value <> Some id ->
                    warn graph n
                      (key ^ " references a different Organization than the page's.")
                      "Reference the page's Organization @id."
                | _ -> ())
            (Ld.values obj key)
        in
        let brands = Hashtbl.create 4 in
        List.iter
          (fun n ->
            List.iter
              (fun b -> Option.iter (fun id -> Hashtbl.replace brands id ()) (Ld.id b))
              (Ld.values n.value "brand"))
          nodes;
        List.iter
          (fun n ->
            List.iter (fun k -> check_org n k n.value) [ "publisher"; "seller"; "provider" ];
            (match Ld.id n.value with
            | Some id when Hashtbl.mem brands id && Ld.has_type n.value [ "Brand" ] ->
                check_org n "owner" n.value
            | _ -> ());
            List.iter
              (fun b -> if Ld.id b = None && Ld.has_type b [ "Brand" ] then check_org n "owner" b)
              (Ld.values n.value "brand");
            (* Dates: valid, and modified no earlier than published. *)
            let dates key =
              List.filter_map
                (fun v ->
                  let s = Option.value ~default:"" (Ld.text v) in
                  match calendar s with
                  | Some x -> Some (s, x)
                  | None ->
                      warn graph n
                        (Printf.sprintf "%s %s is not an ISO 8601 date." key (Text.quote s))
                        "Write a calendar date (2026-12-07) or a date-time with its zone.";
                      None)
                (Ld.values n.value key)
            in
            let published = dates "datePublished" and modified = dates "dateModified" in
            match
              ( List.fold_left
                  (fun acc (s, x) ->
                    match acc with Some (_, y) when snd y >= snd x -> acc | _ -> Some (s, x))
                  None published,
                List.fold_left
                  (fun acc (s, x) ->
                    match acc with Some (_, y) when snd y <= snd x -> acc | _ -> Some (s, x))
                  None modified )
            with
            | Some (p, (pday, pt)), Some (m, (mday, mt)) ->
                let earlier =
                  if String.length p = 10 || String.length m = 10 then mday < pday else mt < pt
                in
                if earlier then
                  warn graph n "dateModified is earlier than datePublished."
                    "Use a modification date on or after publication."
            | _ -> ())
          nodes;
        let canonical = canonical c in
        let lang = Head.lang c in
        let site_has_id = List.exists (fun n -> Ld.id n.value <> None) sites in
        List.iter
          (fun n ->
            (match (canonical, Ld.id n.value) with
            | Some can, Some id ->
                let strip u =
                  match String.index_opt u '#' with Some k -> String.sub u 0 k | None -> u
                in
                if strip id <> Href.href (Href.without_fragment can) then
                  warn graph n "The WebPage @id is not the page's canonical URL."
                    "Use the canonical URL, with an optional #fragment, as the WebPage @id."
            | _ -> ());
            let parts = Ld.values n.value "isPartOf" in
            let ok =
              (parts = [] && not site_has_id)
              || parts <> []
                 && List.for_all
                      (fun r ->
                        match reference r with
                        | Some id -> (
                            match Hashtbl.find_opt ids id with
                            | Some m -> Ld.has_type m.value [ "WebSite" ]
                            | None -> false)
                        | None -> false)
                      parts
            in
            if not ok then
              warn graph n "The WebPage's isPartOf does not reference the WebSite."
                "Set isPartOf to the WebSite's @id.";
            if
              lang <> ""
              && List.exists
                   (fun v -> not (same_language (Option.value ~default:"" (Ld.text v)) lang))
                   (Ld.values n.value "inLanguage")
            then
              warn graph n "The WebPage's inLanguage differs from the page's language."
                "Set inLanguage to the html element's lang.")
          pages;
        (* jsonld.identity: one Organization, one description; references that resolve. *)
        let described = Hashtbl.create 4 in
        List.iter
          (fun n ->
            match Ld.id n.value with
            | Some id when is_org n.value -> (
                let mine = describe n.value in
                match Hashtbl.find_opt described id with
                | Some first ->
                    if conflict first mine then
                      warn identity n
                        (Printf.sprintf
                           "The Organization %s has conflicting name, url, logo or sameAs on this \
                            page."
                           (Text.quote id))
                        "Give this @id the same name, url, logo and sameAs everywhere.";
                    Hashtbl.replace described id (merge first mine)
                | None -> Hashtbl.replace described id mine)
            | _ -> ())
          f.nodes;
        List.iter
          (fun n ->
            List.iter
              (fun key ->
                List.iter
                  (fun r ->
                    (match reference r with
                    | Some id when not (Hashtbl.mem ids id) ->
                        warn identity n
                          (Printf.sprintf "%s references %s, which the page does not define." key
                             (Text.quote id))
                          "Define the referenced node in this page's JSON-LD."
                    | _ -> ());
                    if
                      key = "publisher" && is_org r
                      && not
                           (List.exists
                              (fun v -> String.trim (Option.value ~default:"" (Ld.text v)) <> "")
                              (Ld.values r "name"))
                    then
                      warn identity n "The inline publisher has no name."
                        "Add the publisher's public name.")
                  (Ld.values n.value key))
              [ "publisher"; "seller"; "provider"; "author" ])
          f.nodes
      end)

(* ── FAQ answers visitors can read ── *)

(* The text a FAQ answer may be read from: everything a visitor can open, collapsed <details>
   included (search engines accept them), but not hidden, aria-hidden, scripts, styles,
   templates or noscript. Blocks are kept apart, so words never join across them. *)
let faq_text nodes =
  let module H = Lfm_html.Html in
  let b = Buffer.create 4096 in
  let rec go = function
    | H.Text s -> Buffer.add_string b (H.unescape s)
    | H.Element { name; attrs; children; _ } ->
        (* What a visitor can read, closed parts included: an answer in an accordion counts. *)
        if not (Readable.never_shown name attrs || name = "head") then begin
          Buffer.add_char b ' ';
          List.iter go children;
          Buffer.add_char b ' '
        end
    | H.Origin (_, kids) -> List.iter go kids
    | _ -> ()
  in
  List.iter go nodes;
  Buffer.contents b

let faq_check =
  Check.page "jsonld.faq"
    ~media:
      (Check.Screen "search engines, social cards and structured data read the page that sells it")
    [ faq ] (fun c ->
      let f = Ctx.Fact.get c fact in
      let pages = List.filter (fun n -> Ld.has_type n.value [ "FAQPage" ]) f.nodes in
      if pages <> [] then begin
        let d = Ctx.dom c in
        let ids = Hashtbl.create 8 in
        List.iter
          (fun n ->
            match Ld.id n.value with
            | Some id when List.length (fields n.value) > 1 -> Hashtbl.replace ids id n.value
            | _ -> ())
          f.nodes;
        let resolve r =
          match reference r with
          | Some id -> Option.value ~default:r (Hashtbl.find_opt ids id)
          | None -> r
        in
        let body = Head.body c in
        let visible =
          tokens (match body with Some b -> faq_text (Dom.children d b) | None -> "")
        in
        let plain s =
          (* An answer may hold HTML: compare its text. *)
          match
            Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = s; charset = Some "utf-8" }) ]
          with
          | Ok [ ((), Ok doc) ] -> (
              let dd = Dom.build doc.nodes in
              match
                List.find_opt (fun i -> Dom.name dd i = "body") (List.init (Dom.length dd) Fun.id)
              with
              | Some b -> A11y.visible_text dd b
              | None -> s)
          | _ -> s
        in
        List.iter
          (fun page ->
            List.iter
              (fun item ->
                let q = resolve item in
                if Ld.has_type q [ "Question" ] then begin
                  let name =
                    Text.squash
                      (Option.value ~default:""
                         (Option.bind (List.nth_opt (Ld.values q "name") 0) Ld.text))
                  in
                  if not (matches visible (tokens name) 0) then
                    Ctx.report c faq ~el:page.el
                      (Printf.sprintf "The FAQ question %s is not visible on the page."
                         (Text.quote name))
                      ~fix:"Show the same question on the page and in the FAQPage's mainEntity.";
                  List.iter
                    (fun a ->
                      let text =
                        Option.value ~default:""
                          (Option.bind (List.nth_opt (Ld.values (resolve a) "text") 0) Ld.text)
                      in
                      let want = tokens (if String.contains text '<' then plain text else text) in
                      if not (matches visible want 12) then
                        Ctx.report c faq ~el:page.el
                          (Printf.sprintf "The accepted answer to %s is not visible on the page."
                             (Text.quote name))
                          ~fix:"Render the same answer text on the page and in acceptedAnswer.text.")
                    (Ld.values q "acceptedAnswer")
                end)
              (Ld.values page.value "mainEntity"))
          pages
      end)

let checks = [ structure_check; graph_check; faq_check ]

(* ── Tests ── *)

let%fixture ld ?(lang = "en") ?(extra = "") json body =
  Printf.sprintf
    {|<html lang=%s><head><link rel=canonical href="https://x.dev/p/"><script type="application/ld+json">%s</script>%s</head><body>%s</body></html>|}
    lang json extra body

let%fixture says s rule part = Probe.says ~url:"https://x.dev/p/" checks s rule part
let%fixture quiet s rule = Probe.quiet ~url:"https://x.dev/p/" checks s rule

let%test "blocks and expansion findings" =
  says
    (ld ~extra:{|<script type="application/ld+json">{}</script>|}
       {|{"@context":"https://schema.org","@type":"Thing","name":"a"}|} "")
    "jsonld.block" "2 JSON-LD blocks"
  && says
       (ld {|{"@context":"https://schema.org","@id":1}|} "")
       "jsonld.structure" "An @id is not a string"
  && says (ld {|{"@context":"https://ex.dev/c","name":"a"}|} "") "jsonld.context" "remote context"
  && says (ld {|{"@type":"Thing","nmae":"a"}|} "") "jsonld.dropped" "\"nmae\""
  && quiet (ld {|{"@context":"https://schema.org","@type":"Thing","name":"a"}|} "") "jsonld.dropped"

let%test "graph: one page node with the canonical id, its site and language; dates in order" =
  let good =
    {|{"@context":"https://schema.org","@graph":[{"@type":"WebSite","@id":"https://x.dev/#site"},{"@type":"WebPage","@id":"https://x.dev/p/#page","isPartOf":{"@id":"https://x.dev/#site"},"inLanguage":"en-US","datePublished":"2026-01-02","dateModified":"2026-03-01T10:00:00+01:00"}]}|}
  in
  quiet (ld good "") "jsonld.graph"
  && says
       (ld {|{"@context":"https://schema.org","@type":"WebPage","@id":"https://x.dev/other/"}|} "")
       "jsonld.graph" "not the page's canonical URL"
  && says (ld ~lang:"de" good "") "jsonld.graph" "inLanguage differs"
  && says
       (ld
          {|{"@context":"https://schema.org","@type":"Article","datePublished":"2026-05-02","dateModified":"2026-05-01"}|}
          "")
       "jsonld.graph" "earlier than datePublished"
  && says
       (ld {|{"@context":"https://schema.org","@type":"Article","datePublished":"May 2026"}|} "")
       "jsonld.graph" "not an ISO 8601 date"
  && says
       (ld
          {|{"@context":"https://schema.org","@graph":[{"@type":"Organization","name":"A"},{"@type":"Organization","name":"B"}]}|}
          "")
       "jsonld.graph" "2 Organization nodes"
  && says
       (ld
          {|{"@context":"https://schema.org","@type":"Product","name":"P","offers":{"@type":"Offer","seller":{"@type":"Organization","name":"A"}}}|}
          "")
       "jsonld.graph" "seller describes an entity inline"

let%test "identity: one description per Organization; references resolve" =
  says
    (ld
       {|{"@context":"https://schema.org","@graph":[{"@type":"Organization","@id":"#o","name":"A"},{"@type":"Article","publisher":{"@type":"Organization","@id":"#o","name":"B"}}]}|}
       "")
    "jsonld.identity" "conflicting"
  && says
       (ld {|{"@context":"https://schema.org","@type":"Article","author":{"@id":"#me"}}|} "")
       "jsonld.identity" "does not define"
  && quiet
       (ld
          {|{"@context":"https://schema.org","@graph":[{"@type":"Person","@id":"#me","name":"M"},{"@type":"Article","author":{"@id":"#me"}}]}|}
          "")
       "jsonld.identity"

let%test "faq: questions and answers are on the page" =
  let data q a =
    Printf.sprintf
      {|{"@context":"https://schema.org","@type":"FAQPage","mainEntity":[{"@type":"Question","name":"%s","acceptedAnswer":{"@type":"Answer","text":"%s"}}]}|}
      q a
  in
  quiet
    (ld
       (data "How long does it take?" "About <b>two</b> weeks.")
       "<h3>How long does it take?</h3><p>About two weeks, usually.</p>")
    "jsonld.faq"
  && says
       (ld (data "Is it safe?" "Yes.") "<p>Nothing here.</p>")
       "jsonld.faq" "\"Is it safe?\" is not visible"
  && says
       (ld
          (data "Why?" "Because we care deeply.")
          "<h3>Why?</h3><p hidden>Because we care deeply.</p>")
       "jsonld.faq" "accepted answer"

let%test "calendar dates: day-only and zoned instants" =
  calendar "2026-02-29" = None
  && calendar "2024-02-29" <> None
  && (match (calendar "2026-03-01T00:30:00+01:00", calendar "2026-02-28T23:45Z") with
    | Some (_, a), Some (_, b) -> a < b
    | _ -> false)
  && calendar "2026-13-01" = None
  && calendar "May 2026" = None
