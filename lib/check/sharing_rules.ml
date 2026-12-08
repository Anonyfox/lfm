(* The sharing family: what preview crawlers read beyond Open Graph's four fields (seo.social owns
   those): platform tags, media sizes, X player cards, Discord component embeds, Farcaster mini-app
   embeds and Snapchat stickers. Media lfm ships is read from its bytes; remote media is reported as
   not inspected, never fetched. Ported from Go lfm's sharing rules, split by severity. *)
open Lfm_base

let discovery =
  Rule.define "sharing.discovery"
    "Platform share tags are single, filled and point at public media."
    ~help:
      "Errors for a platform share field that is repeated or empty (twitter:player, \
       snapchat:sticker, fc:miniapp, fediverse:creator, the Slack label and data pairs, …), for \
       audio, video, stream and oEmbed URLs that are not public absolute URLs, and for media \
       dimensions that are not positive whole pixels. Platforms then pick one of several values, \
       or show a plain link. Keep one filled value per field and point media at deployed public \
       files."

let placement =
  Rule.define "sharing.placement" ~severity:Severity.Warning
    "Platform share tags sit early in <head>, in the form crawlers read."
    ~help:
      "Warns for platform tags outside <head> or with the wrong attribute (property= for \
       snapchat:, name= for the others), share tags that start after the first 32 KiB of HTML, a \
       Slack label without its data, an unknown or legacy X card type, an oEmbed link outside \
       <head>, and a Content-Security-Policy meta tag with frame-ancestors, which browsers ignore \
       there. Crawlers read only the initial <head>, often only its first kilobytes. Put share \
       tags early in <head>, before bulky inline CSS."

let card =
  Rule.define "sharing.card" ~severity:Severity.Warning
    "The share image is a large X card at 1200 by 630 pixels."
    ~help:
      "Warns when the page has an og:image but no summary_large_image X card, when twitter:image \
       is another image than og:image, and when the image is not 1200 by 630 pixels. Platforms \
       then show different or cropped previews of one link. Use one 1200x630 image for both, or \
       declare a player or app card on purpose."

let media =
  Rule.define "sharing.media" ~severity:Severity.Warning
    "Share images state their size and alt text, and the size is true."
    ~help:
      "Warns when an og:image lacks og:image:alt, og:image:width or og:image:height after it, when \
       twitter:image has no twitter:image:alt, and when the stated size differs from the image lfm \
       ships. Platforms lay out the card from the size before fetching, and read the alt text to \
       people who cannot see it. State the real size and a useful description; an empty alt on \
       purpose is kept."

let x_player =
  Rule.define "sharing.x-player" "X player cards have an https player, a poster and a size."
    ~help:
      "Errors when twitter:card=player lacks a public https twitter:player, positive whole \
       twitter:player:width and height, or a public twitter:image poster. X then shows a plain \
       link or a broken frame. Declare every player field in <head>, and allow framing on the \
       player's own route."

let x_player_fallback =
  Rule.define "sharing.x-player-fallback" ~severity:Severity.Warning
    "X player cards say what they show to clients without the player."
    ~help:
      "Warns when a player card has no title or description (twitter: or og:), and when \
       twitter:player is declared without twitter:card=player. Clients that show a poster or a \
       link need the text, and the player is ignored without the card type."

let discord =
  Rule.define "sharing.discord" "Discord component embeds are valid JSON within Discord's limits."
    ~help:
      "Errors for more than one discord:component-embed, one outside <head> or of another type, \
       linked JSON on an unrelated host, a script with src, JSON that is malformed, has duplicate \
       keys or exceeds 3,000 bytes, a root that is not one Container, component types or nesting \
       Discord does not allow, button keys it does not know, buttons without label or link style \
       5, URLs that are not public or too long, more than 40 components or 10 gallery items. \
       Discord rejects the whole payload on one bad field and falls back to the plain preview."

let discord_return =
  Rule.define "sharing.discord-return" ~severity:Severity.Warning
    "A Discord component embed offers a link back."
    ~help:
      "Warns when a valid Discord component embed has no enabled link button. People who see the \
       preview then have no direct way to the page, a result or a next step. Add one link button \
       that continues the visit."

let farcaster =
  Rule.define "sharing.farcaster" "Farcaster mini-app embeds are valid and launch with an image."
    ~help:
      "Errors for fc:miniapp or fc:frame JSON that is malformed or has duplicate keys, a version \
       other than \"1\", no button title, an action other than launch_miniapp or launch_frame, \
       targets that are not https, an image URL over 1,024 characters, and a shipped image that is \
       not PNG, JPEG, GIF or WebP, 10 MB or larger, or not 3:2 within 600x400 to 3000x2000 pixels. \
       Farcaster clients drop an invalid embed. Fix the reported field; legacy fc:frame=vNext is \
       left alone."

let snapchat =
  Rule.define "sharing.snapchat"
    "Snapchat stickers are public 400x400 PNG or WebP files under 1 MB."
    ~help:
      "Errors for a snapchat:sticker URL that is not public and a shipped sticker that is not PNG \
       or WebP, is 1 MB or larger, or is not 400 by 400 pixels. Snapchat refuses other stickers, \
       so the share fails. Export the sticker to the spec."

let unchecked =
  Rule.define "sharing.unchecked" ~severity:Severity.Warning
    "Platform media and payloads are files lfm ships, so their limits are checked."
    ~help:
      "Warns when a Discord JSON file, a Farcaster image or a Snapchat sticker is not a file this \
       site ships, or its size cannot be read. lfm never fetches remote files, so nothing about \
       their format, size or limits was verified. Ship them with the site, or check them in the \
       platform's own preview debugger."

let rules =
  [ discovery; placement; card; media; x_player; x_player_fallback; discord; discord_return;
    farcaster; snapchat; unchecked ]
[@@ocamlformat "disable"]

(* ── Reading the head ── *)

(* HTML elements by interned tag: an integer compare, and a misspelt name fails at start-up. *)
let t_head = Tag.v "head"
let t_link = Tag.v "link"
let t_meta = Tag.v "meta"
let t_script = Tag.v "script"
let attr d i k = Option.value ~default:"" (Dom.attr d i k)

let key d i =
  match String.lowercase_ascii (String.trim (attr d i "property")) with
  | "" -> String.lowercase_ascii (String.trim (attr d i "name"))
  | k -> k

let rec in_head d i = i >= 0 && (Dom.is d i t_head || in_head d (Dom.parent d i))

type page = {
  c : Ctx.t;
  d : Dom.t;
  metas : (string * int) list;  (** Every <meta> outside templates, by key, in order. *)
  base : Href.t option;
}

let meta p k = List.filter_map (fun (k', i) -> if k' = k then Some i else None) p.metas
let value p k = match meta p k with i :: _ -> String.trim (attr p.d i "content") | [] -> ""

let resolve p v =
  match (p.base, Href.parse (String.trim v)) with
  | _, Ok u -> Some u
  | Some b, Error _ -> Result.to_option (Href.parse ~base:b (String.trim v))
  | None, Error _ -> None

(* A URL fetched from the platform's servers: absolute, public; for navigation a #fragment may stay. *)
let public ?(https = false) ?(navigation = false) v =
  match Href.parse (String.trim v) with
  | Ok u ->
      let u' = if navigation then Href.without_fragment u else u in
      Web.public (Href.href u') && ((not https) || u.scheme = "https")
  | Error _ -> false

(* What lfm ships at a URL: its bytes, for platform payloads and media. *)
let shipped p v =
  Option.bind (resolve p v) (fun u -> (Ctx.page p.c).asset (Href.href (Href.without_fragment u)))

let url_error p el rule v what ~https =
  Ctx.report p.c rule ~el
    (Printf.sprintf "%s needs a public absolute %s URL, not %s." what
       (if https then "https" else "http(s)")
       (Text.quote v))
    ~fix:
      "Point it at the deployed public file or page: no relative path, data:, local host or \
       credentials."

(* Positive whole pixels. *)
let pixels s = match Text.natural s with Some n when n > 0 -> Some n | _ -> None

(* JSON a platform reads strictly: duplicate keys are ambiguous, and depth stays small. *)
let strict_json s =
  match Json.of_string s with
  | Error e -> Error ("is not valid JSON (" ^ e ^ ")")
  | Ok j -> (
      let rec check depth (v : Json.t) =
        if depth > 64 then Some "nests deeper than 64 levels"
        else
          match v with
          | `Assoc m ->
              let keys = List.map fst m in
              if List.length (List.sort_uniq compare keys) <> List.length keys then
                Some "repeats a key"
              else List.find_map (fun (_, x) -> check (depth + 1) x) m
          | `List l -> List.find_map (check (depth + 1)) l
          | _ -> None
      in
      match check 0 j with Some e -> Error e | None -> Ok j)

let field (j : Json.t) k = match j with `Assoc m -> List.assoc_opt k m | _ -> None
let str j k = match field j k with Some (`String s) -> s | _ -> ""
let int j k = match field j k with Some (`Int n) -> Some n | _ -> None

let scalar_keys =
  [ "twitter:player"; "twitter:player:width"; "twitter:player:height"; "twitter:player:stream";
    "twitter:player:stream:content_type"; "snapchat:sticker"; "snapchat:app_id"; "fediverse:creator";
    "fc:miniapp"; "fc:frame"; "twitter:label1"; "twitter:data1"; "twitter:label2"; "twitter:data2" ]
[@@ocamlformat "disable"]

(* ── sharing.discovery and sharing.placement ── *)

let discovery_check p =
  let report = Ctx.report p.c in
  List.iter
    (fun k ->
      let nodes = meta p k in
      (match nodes with
      | _ :: second :: _ ->
          report discovery ~el:second
            (Printf.sprintf "%s is declared more than once." k)
            ~fix:"Keep one value: platforms pick either."
      | _ -> ());
      List.iter
        (fun i ->
          let x = String.starts_with ~prefix:"twitter:" k in
          if (not x) && not (in_head p.d i) then
            report placement ~el:i (k ^ " is outside <head>.")
              ~fix:"Move it into <head>: crawlers run no scripts and read the head.";
          let want = if String.starts_with ~prefix:"snapchat:" k then "property" else "name" in
          if (not x) && not (Text.equal_ci (String.trim (attr p.d i want)) k) then
            report placement ~el:i
              (Printf.sprintf "%s is set with the wrong attribute." k)
              ~fix:(Printf.sprintf "Use %s=\"%s\"." want k);
          if String.trim (attr p.d i "content") = "" then
            report discovery ~el:i (k ^ " is empty.") ~fix:"Give it its value, or remove the tag.")
        nodes)
    scalar_keys;
  (* Share tags starting after the first 32 KiB of what ships. *)
  let bytes = (Ctx.page p.c).bytes in
  let first =
    List.fold_left
      (fun acc m -> match Text.find bytes m with Some k -> min acc k | None -> acc)
      max_int
      [
        "property=\"og:";
        "property=og:";
        "name=\"twitter:";
        "name=twitter:";
        "name=\"fc:";
        "property=\"snapchat:";
      ]
  in
  (if first <> max_int && first >= 32 * 1024 then
     match
       List.find_opt
         (fun (k, _) ->
           List.exists
             (fun pre -> String.starts_with ~prefix:pre k)
             [ "og:"; "twitter:"; "fc:"; "snapchat:" ])
         p.metas
     with
     | Some (_, i) ->
         report placement ~el:i
           (Printf.sprintf "Share tags start %d KiB into the page, after what some crawlers read."
              (first / 1024))
           ~fix:"Move them ahead of inline CSS and other bulky head content."
     | None -> ());
  for i = 0 to Dom.length p.d - 1 do
    if
      (not (Dom.in_template p.d i))
      && Dom.is p.d i t_meta
      && Text.equal_ci (attr p.d i "http-equiv") "content-security-policy"
      && List.exists
           (fun dir ->
             match A11y.words (String.lowercase_ascii dir) with
             | "frame-ancestors" :: _ -> true
             | _ -> false)
           (String.split_on_char ';' (attr p.d i "content"))
    then
      report placement ~el:i
        "frame-ancestors in a meta Content-Security-Policy is ignored by browsers."
        ~fix:"Send it as an HTTP header on the player's route.";
    if
      (not (Dom.in_template p.d i))
      && Dom.is p.d i t_link
      && List.exists (Text.equal_ci "alternate") (A11y.words (attr p.d i "rel"))
      && List.mem
           (String.lowercase_ascii (attr p.d i "type"))
           [ "application/json+oembed"; "text/xml+oembed" ]
    then begin
      let href = attr p.d i "href" in
      if not (public href) then url_error p i discovery href "The oEmbed link" ~https:false;
      if not (in_head p.d i) then
        report placement ~el:i "The oEmbed link is outside <head>." ~fix:"Move it into <head>."
    end
  done;
  List.iter
    (fun k ->
      List.iter
        (fun i ->
          let v = attr p.d i "content" in
          let https = String.ends_with ~suffix:":secure_url" k || k = "twitter:player:stream" in
          if not (public ~https v) then url_error p i discovery v k ~https)
        (meta p k))
    [
      "og:video";
      "og:video:url";
      "og:video:secure_url";
      "og:audio";
      "og:audio:url";
      "og:audio:secure_url";
      "twitter:player:stream";
    ];
  List.iter
    (fun k ->
      List.iter
        (fun i ->
          if pixels (attr p.d i "content") = None then
            report discovery ~el:i
              (k ^ " is not a positive whole number of pixels.")
              ~fix:"Write the real size as digits, without px.")
        (meta p k))
    [ "og:image:width"; "og:image:height"; "og:video:width"; "og:video:height" ];
  List.iter
    (fun (l, dt) ->
      if value p l <> "" <> (value p dt <> "") then
        report placement
          (Printf.sprintf "The Slack preview pair %s and %s is incomplete." l dt)
          ~fix:"Give both a label and its value, or remove the pair.")
    [ ("twitter:label1", "twitter:data1"); ("twitter:label2", "twitter:data2") ];
  List.iter
    (fun i ->
      match String.trim (attr p.d i "content") with
      | "" | "summary" | "summary_large_image" | "player" | "app" -> ()
      | v ->
          report placement ~el:i
            (Printf.sprintf "twitter:card %s is not a current X card type." (Text.quote v))
            ~fix:"Use summary, summary_large_image, player or app.")
    (meta p "twitter:card")

(* ── sharing.media and sharing.card ── *)

type image = { root : int; alt : int option; width : int option; height : int option }

(* Each og:image with the descriptors that follow it, up to the next og:image. *)
let images p =
  List.rev
    (List.fold_left
       (fun acc (k, i) ->
         match (k, acc) with
         | ("og:image" | "og:image:url"), _ ->
             { root = i; alt = None; width = None; height = None } :: acc
         | "og:image:alt", im :: rest -> { im with alt = Some i } :: rest
         | "og:image:width", im :: rest -> { im with width = Some i } :: rest
         | "og:image:height", im :: rest -> { im with height = Some i } :: rest
         | _ -> acc)
       [] p.metas)

(* The real size of a share image lfm ships. *)
let real_size p v =
  match
    Option.bind (resolve p v) (fun u ->
        (Ctx.page p.c).shipped (Href.href (Href.without_fragment u)))
  with
  | Some { pixels = Some wh; _ } -> Some wh
  | _ -> Option.bind (shipped p v) (fun b -> Option.bind (Image_head.read b) (fun h -> h.size))

let media_check p =
  let report = Ctx.report p.c in
  let ims = images p in
  List.iter
    (fun im ->
      let missing =
        List.filter_map
          (fun (k, x) -> if x = None then Some ("og:image:" ^ k) else None)
          [ ("alt", im.alt); ("width", im.width); ("height", im.height) ]
      in
      if missing <> [] then
        report media ~el:im.root
          ("The share image lacks " ^ String.concat ", " missing ^ ".")
          ~fix:"State its real pixel size and a useful description right after og:image.";
      match real_size p (attr p.d im.root "content") with
      | Some (w, h) ->
          List.iter
            (fun (axis, node, real) ->
              Option.iter
                (fun i ->
                  match pixels (attr p.d i "content") with
                  | Some n when n <> real ->
                      report media ~el:i
                        (Printf.sprintf "og:image:%s says %d, but the image is %d pixels %s." axis n
                           real axis)
                        ~fix:"State the shipped image's real size."
                  | _ -> ())
                node)
            [ ("width", im.width, w); ("height", im.height, h) ]
      | None -> ())
    ims;
  (match (meta p "twitter:image", meta p "twitter:image:alt") with
  | i :: _, [] ->
      report media ~el:i "twitter:image has no twitter:image:alt."
        ~fix:"Describe the image for people who cannot see it."
  | _ -> ());
  match ims with
  | primary :: _ when String.trim (attr p.d primary.root "content") <> "" -> (
      let v = String.trim (attr p.d primary.root "content") in
      match value p "twitter:card" with
      | "app" | "player" -> ()
      | c ->
          if c <> "summary_large_image" then
            report card ~el:primary.root "The share image has no large X card."
              ~fix:"Set twitter:card to summary_large_image.";
          (match meta p "twitter:image" with
          | i :: _ ->
              let same a b =
                match (resolve p a, resolve p b) with
                | Some x, Some y -> Href.href x = Href.href y
                | _ -> String.trim a = String.trim b
              in
              if not (same (attr p.d i "content") v) then
                report card ~el:i "twitter:image is another image than og:image."
                  ~fix:"Point both at the same image."
          | [] -> ());
          let off =
            (match
               ( Option.bind primary.width (fun i -> pixels (attr p.d i "content")),
                 Option.bind primary.height (fun i -> pixels (attr p.d i "content")) )
             with
              | Some w, Some h -> (w, h) <> (1200, 630)
              | _ -> false)
            || match real_size p v with Some wh -> wh <> (1200, 630) | None -> false
          in
          if off then
            report card ~el:primary.root "The share image is not 1200 by 630 pixels."
              ~fix:"Export it at 1200x630, the size every platform crops to.")
  | _ -> ()

(* ── X player cards ── *)

let player_check p =
  let report = Ctx.report p.c in
  match meta p "twitter:card" with
  | carrier :: _ when value p "twitter:card" = "player" ->
      List.iter
        (fun k ->
          match meta p k with
          | i :: _ when String.trim (attr p.d i "content") <> "" ->
              let v = attr p.d i "content" in
              if k = "twitter:player" || k = "twitter:image" then
                begin if not (public ~https:true ~navigation:(k = "twitter:player") v) then
                  url_error p i x_player v k ~https:true
                end
              else if pixels v = None then
                report x_player ~el:i
                  (k ^ " is not a positive whole number of pixels.")
                  ~fix:"Write the player's size as digits."
          | _ ->
              report x_player ~el:carrier
                (Printf.sprintf "The X player card has no %s." k)
                ~fix:
                  "Declare the https player, its width and height, and a public poster image in \
                   <head>.")
        [ "twitter:player"; "twitter:player:width"; "twitter:player:height"; "twitter:image" ];
      List.iter
        (fun f ->
          if value p ("twitter:" ^ f) = "" && value p ("og:" ^ f) = "" then
            report x_player_fallback ~el:carrier
              (Printf.sprintf "The X player card has no %s for clients without the player." f)
              ~fix:(Printf.sprintf "Set twitter:%s or og:%s." f f))
        [ "title"; "description" ]
  | _ -> (
      match meta p "twitter:player" with
      | i :: _ ->
          report x_player_fallback ~el:i "twitter:player is declared without twitter:card=player."
            ~fix:"Set twitter:card to player."
      | [] -> ())

(* ── Discord component embeds ── *)

let related a b =
  let a = String.lowercase_ascii a and b = String.lowercase_ascii b in
  a = b || String.ends_with ~suffix:("." ^ b) a || String.ends_with ~suffix:("." ^ a) b

type discord_state = {
  mutable count : int;
  mutable gallery : int;
  mutable buttons : int;
  mutable bad : bool;
}

let discord_check p =
  let report = Ctx.report p.c in
  let carriers =
    List.filter
      (fun i ->
        (not (Dom.in_template p.d i))
        && (not (Dom.foreign p.d i))
        && ((Dom.is p.d i t_script && attr p.d i "id" = "discord:component-embed")
           || Dom.is p.d i t_link
              && List.exists
                   (Text.equal_ci "discord:component-embed")
                   (A11y.words (attr p.d i "rel"))))
      (List.init (Dom.length p.d) Fun.id)
  in
  (match carriers with
  | _ :: second :: _ ->
      report discord ~el:second "The page declares more than one Discord component embed."
        ~fix:"Keep one inline payload or one linked file."
  | _ -> ());
  List.iter
    (fun el ->
      let st = { count = 0; gallery = 0; buttons = 0; bad = false } in
      let bad m fix =
        st.bad <- true;
        report discord ~el m ~fix
      in
      let at path m =
        bad
          (Printf.sprintf "Discord %s: %s." path m)
          "Fix the field against Discord's component-embed schema: one bad field voids the payload."
      in
      if not (in_head p.d el) then
        bad "The Discord component embed is outside <head>."
          "Move it into <head>: Discord runs no scripts.";
      (match String.lowercase_ascii (String.trim (attr p.d el "type")) with
      | "application/json" | "application/vnd.discord.component-embed+json" -> ()
      | _ ->
          bad "The Discord component embed has another type than JSON."
            "Use type=\"application/json\".");
      let payload =
        if Dom.is p.d el t_link then begin
          let href = attr p.d el "href" in
          if not (public href) then (
            url_error p el discord href "The Discord JSON link" ~https:false;
            None)
          else begin
            (match
               ( Option.bind (Page.base (Ctx.page p.c)) (fun u -> Result.to_option (Href.parse u)),
                 Href.parse href )
             with
            | Some base, Ok u when not (related (Href.host_string base) (Href.host_string u)) ->
                bad "The Discord JSON is on an unrelated host."
                  "Serve it from the page's host, a parent domain or a subdomain."
            | _ -> ());
            match shipped p href with
            | Some b -> Some b
            | None ->
                report unchecked ~el
                  "The linked Discord JSON is not a file this site ships, so it was not checked."
                  ~fix:"Ship it with the site, or check it in Discord's embed debugger.";
                None
          end
        end
        else begin
          if Dom.has p.d el "src" then
            bad "The Discord script uses src."
              "Put the JSON inline, or link it with rel=discord:component-embed.";
          Some (Dom.raw p.d el)
        end
      in
      Option.iter
        (fun raw ->
          if String.length raw > 3000 then
            at "payload" (Printf.sprintf "is %d bytes, over Discord's 3,000" (String.length raw))
          else
            match strict_json raw with
            | Error e -> at "payload" e
            | Ok j ->
                let destination v path limit navigation =
                  if not (public ~navigation v) then
                    url_error p el discord v ("The Discord " ^ path) ~https:false;
                  if Utf8.length v > limit then
                    at path (Printf.sprintf "is longer than %d characters" limit)
                in
                let media v path =
                  match field v "url" with
                  | Some (`String u) -> destination u (path ^ ".url") 2048 false
                  | _ -> at path "needs a media object with a url"
                in
                let rec component (v : Json.t) path depth =
                  st.count <- st.count + 1;
                  match (v, int v "type") with
                  | `Assoc _, Some kind when depth > 0 || kind = 17 -> (
                      let children min max allowed =
                        match field v "components" with
                        | Some (`List l) when List.length l >= min && List.length l <= max ->
                            List.iteri
                              (fun k c ->
                                let cp = Printf.sprintf "%s.components[%d]" path k in
                                (match int c "type" with
                                | Some t when not (List.mem t allowed) ->
                                    at cp "this component type is not allowed here"
                                | _ -> ());
                                component c cp 1)
                              l
                        | _ ->
                            at (path ^ ".components")
                              (Printf.sprintf "needs %d to %d children" min max)
                      in
                      match kind with
                      | 17 ->
                          if depth <> 0 then at path "a Container cannot hold another Container"
                          else children 1 39 [ 1; 9; 10; 12; 14 ]
                      | 1 -> children 1 5 [ 2 ]
                      | 9 ->
                          children 1 3 [ 10 ];
                          let acc = Option.value ~default:`Null (field v "accessory") in
                          (match int acc "type" with
                          | Some (2 | 11) -> ()
                          | _ -> at (path ^ ".accessory") "needs a Button (2) or a Thumbnail (11)");
                          component acc (path ^ ".accessory") (depth + 1)
                      | 2 ->
                          if int v "style" <> Some 5 then
                            at (path ^ ".style") "buttons must use link style 5";
                          (match v with
                          | `Assoc m ->
                              let extra =
                                List.filter
                                  (fun k ->
                                    not
                                      (List.mem k
                                         [
                                           "id";
                                           "type";
                                           "url";
                                           "style";
                                           "label";
                                           "emoji";
                                           "disabled";
                                         ]))
                                  (List.map fst m)
                              in
                              if extra <> [] then
                                at path
                                  ("has button keys Discord rejects: " ^ String.concat ", " extra)
                          | _ -> ());
                          (match field v "label" with
                          | Some (`String _) | None -> ()
                          | _ -> at (path ^ ".label") "must be text");
                          (match field v "disabled" with
                          | Some (`Bool _) | None -> ()
                          | _ -> at (path ^ ".disabled") "must be true or false");
                          let label = String.trim (str v "label") in
                          if Utf8.length label > 80 then
                            at (path ^ ".label") "is longer than 80 characters";
                          let emoji = Option.value ~default:`Null (field v "emoji") in
                          if label = "" && str emoji "name" = "" && str emoji "id" = "" then
                            at path "a button needs a label or an emoji";
                          destination (str v "url") (path ^ ".url") 512 true;
                          if field v "disabled" <> Some (`Bool true) then
                            st.buttons <- st.buttons + 1
                      | 10 ->
                          if String.trim (str v "content") = "" then
                            at (path ^ ".content") "a Text Display needs text"
                      | 11 -> media (Option.value ~default:`Null (field v "media")) (path ^ ".media")
                      | 12 -> (
                          match field v "items" with
                          | Some (`List (_ :: _ as items)) ->
                              st.gallery <- st.gallery + List.length items;
                              List.iteri
                                (fun k it ->
                                  media
                                    (Option.value ~default:`Null (field it "media"))
                                    (Printf.sprintf "%s.items[%d].media" path k))
                                items
                          | _ -> at (path ^ ".items") "a Media Gallery needs at least one item")
                      | 14 -> ()
                      | _ -> at (path ^ ".type") "is not a component type link previews support")
                  | `Assoc _, _ ->
                      at (path ^ ".type")
                        "needs an integer component type; the root is a Container (17)"
                  | _ -> at path "needs a component object"
                in
                (match j with
                | `Assoc [ ("component", root) ] -> component root "component" 0
                | _ -> at "payload" "needs exactly one top-level component object");
                if st.count > 40 then
                  at "payload" (Printf.sprintf "has %d components, over Discord's 40" st.count);
                if st.gallery > 10 then
                  at "payload" (Printf.sprintf "has %d gallery items, over Discord's 10" st.gallery))
        payload;
      if Option.is_some payload && (not st.bad) && st.buttons = 0 then
        report discord_return ~el "The Discord preview has no link button back to the page."
          ~fix:"Add an enabled link button (style 5) that continues the visit.")
    carriers

(* ── Farcaster and Snapchat: payloads and the media they ship ── *)

let inspect p el rule v what judge =
  match shipped p v with
  | None ->
      Ctx.report p.c unchecked ~el
        (Printf.sprintf "The %s is not a file this site ships, so its limits were not checked." what)
        ~fix:"Ship it with the site, or check it in the platform's preview tools."
  | Some b -> (
      match Image_head.read b with
      | Some h -> (
          match judge h (String.length b) with
          | [] ->
              if h.size = None && h.format <> Image_head.Svg then
                Ctx.report p.c unchecked ~el
                  (Printf.sprintf "The %s's size could not be read." what)
                  ~fix:"Re-export it as a plain PNG, JPEG or WebP."
          | problems ->
              Ctx.report p.c rule ~el
                (Printf.sprintf "The %s %s: %s." what (Filename.basename v)
                   (String.concat "; " problems))
                ~fix:"Export it to the platform's spec and rebuild.")
      | None ->
          Ctx.report p.c rule ~el
            (Printf.sprintf "The %s %s is not an image." what (Filename.basename v))
            ~fix:"Point it at a PNG, JPEG or WebP file.")

let farcaster_check p =
  let report = Ctx.report p.c in
  List.iter
    (fun k ->
      List.iter
        (fun el ->
          let content = attr p.d el "content" in
          if not (k = "fc:frame" && String.trim content = "vNext") then
            match strict_json content with
            | Error e ->
                report farcaster ~el (Printf.sprintf "%s %s." k e)
                  ~fix:"Put one MiniAppEmbed JSON object in content."
            | Ok j ->
                if field j "version" <> Some (`String "1") then
                  report farcaster ~el
                    (k ^ "'s version is not the string \"1\".")
                    ~fix:"Set \"version\": \"1\".";
                let image = str j "imageUrl" in
                if not (public ~https:true image) then
                  url_error p el farcaster image (k ^ " imageUrl") ~https:true
                else if Utf8.length image > 1024 then
                  report farcaster ~el
                    (k ^ "'s imageUrl is longer than 1,024 characters.")
                    ~fix:"Use a shorter image URL; keep state in the launch URL."
                else
                  inspect p el farcaster image "Farcaster embed image" (fun h bytes ->
                      List.filter_map Fun.id
                        [
                          (if List.mem h.format [ Png; Jpeg; Gif; Webp ] then None
                           else Some "use PNG, JPEG, GIF or WebP");
                          (if bytes >= 10_000_000 then
                             Some (Printf.sprintf "%d bytes, at or over 10 MB" bytes)
                           else None);
                          (match h.size with
                          | Some (w, hh)
                            when w < 600 || hh < 400 || w > 3000 || hh > 2000 || w * 2 <> hh * 3 ->
                              Some
                                (Printf.sprintf "%dx%d, not 3:2 within 600x400 to 3000x2000" w hh)
                          | _ -> None);
                        ]);
                let button = Option.value ~default:`Null (field j "button") in
                if String.trim (str button "title") = "" then
                  report farcaster ~el (k ^ " has no button title.")
                    ~fix:"Give the launch button a label that names the action.";
                let action = Option.value ~default:`Null (field button "action") in
                (match str action "type" with
                | "launch_miniapp" | "launch_frame" -> ()
                | _ ->
                    report farcaster ~el
                      (k ^ "'s button action is not launch_miniapp or launch_frame.")
                      ~fix:"Use the launch action.");
                List.iter
                  (fun f ->
                    match field action f with
                    | Some (`String u) ->
                        if not (public ~https:true ~navigation:(f = "url") u) then
                          url_error p el farcaster u (k ^ " button.action." ^ f) ~https:true
                    | Some _ ->
                        report farcaster ~el
                          (Printf.sprintf "%s button.action.%s is not text." k f)
                          ~fix:"Write the URL as a string."
                    | None -> ())
                  [ "url"; "splashImageUrl" ])
        (meta p k))
    [ "fc:miniapp"; "fc:frame" ]

let snapchat_check p =
  List.iter
    (fun el ->
      let v = attr p.d el "content" in
      if not (public v) then url_error p el snapchat v "snapchat:sticker" ~https:false
      else
        inspect p el snapchat v "Snapchat sticker" (fun h bytes ->
            List.filter_map Fun.id
              [
                (if h.format = Png || h.format = Webp then None
                 else Some "use PNG, or WebP when animated");
                (if bytes >= 1_000_000 then Some (Printf.sprintf "%d bytes, at or over 1 MB" bytes)
                 else None);
                (match h.size with
                | Some (w, hh) when (w, hh) <> (400, 400) ->
                    Some (Printf.sprintf "%dx%d, not 400x400" w hh)
                | _ -> None);
              ]))
    (meta p "snapchat:sticker")

let check =
  Check.page "sharing" rules (fun c ->
      let d = Ctx.dom c in
      let metas =
        List.filter_map
          (fun i ->
            if Dom.is d i t_meta && not (Dom.in_template d i) then Some (key d i, i) else None)
          (List.init (Dom.length d) Fun.id)
      in
      let base =
        Option.bind
          (match Styles.base c with Some b -> Some b | None -> Page.base (Ctx.page c))
          (fun u -> Result.to_option (Href.parse u))
      in
      let p = { c; d; metas; base } in
      discovery_check p;
      media_check p;
      player_check p;
      discord_check p;
      farcaster_check p;
      snapchat_check p)

let checks = [ check ]

(* ── Tests ── *)

let%fixture found ?(files = []) s =
  match Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = s; charset = Some "utf-8" }) ] with
  | Ok [ ((), Ok doc) ] ->
      Engine.run (Engine.plan checks)
        (Page.v ~url:"https://x.dev/p/"
           ~asset:(fun u -> List.assoc_opt u files)
           ~file:"p" ~bytes:s doc.nodes)
      |> List.map (fun (f : Diagnostic.t) -> (Rule_id.to_string f.rule, f.message))
  | _ -> []

let%fixture has l rule part = List.exists (fun (r, m) -> r = rule && Text.contains m part) l
let%fixture none l rule = not (List.exists (fun (r, _) -> r = rule) l)
let%fixture head s = "<html><head>" ^ s ^ "</head><body><p>x</p></body></html>"

let%fixture png w h =
  let be32 v = String.init 4 (fun i -> Char.chr ((v lsr (8 * (3 - i))) land 0xff)) in
  "\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR" ^ be32 w ^ be32 h ^ String.make 8 '\000'

let%test "discovery and placement" =
  has
    (found
       (head
          {|<meta name="fediverse:creator" content="@a@b"><meta name="fediverse:creator" content="@c@d">|}))
    "sharing.discovery" "more than once"
  && has
       (found (head {|<meta property="og:video" content="/v.mp4">|}))
       "sharing.discovery" "public absolute"
  && has
       (found (head {|<meta property="og:image:width" content="1200px">|}))
       "sharing.discovery" "positive whole"
  && has
       (found (head {|<meta name="twitter:label1" content="Price">|}))
       "sharing.placement" "incomplete"
  && has
       (found (head {|<meta name="twitter:card" content="product">|}))
       "sharing.placement" "not a current X card"
  && has
       (found
          (head
             ({|<style>|} ^ String.make 33000 ' '
            ^ {|</style><meta property="og:title" content="T">|})))
       "sharing.placement" "32 KiB into"
  && none (found (head {|<meta name="fediverse:creator" content="@a@b.dev">|})) "sharing.discovery"

let%test "share image: size, alt and the large card" =
  let files =
    [ ("https://x.dev/share.png", png 1200 630); ("https://x.dev/small.png", png 600 315) ]
  in
  let og src w h =
    Printf.sprintf
      {|<meta property="og:image" content="%s"><meta property="og:image:width" content="%d"><meta property="og:image:height" content="%d"><meta property="og:image:alt" content="A jar"><meta name="twitter:card" content="summary_large_image">|}
      src w h
  in
  none (found ~files (head (og "https://x.dev/share.png" 1200 630))) "sharing.card"
  && none (found ~files (head (og "https://x.dev/share.png" 1200 630))) "sharing.media"
  && has
       (found ~files (head (og "https://x.dev/small.png" 600 315)))
       "sharing.card" "not 1200 by 630"
  && has
       (found ~files (head (og "https://x.dev/share.png" 1000 630)))
       "sharing.media" "says 1000, but the image is 1200"
  && has
       (found ~files (head {|<meta property="og:image" content="https://x.dev/share.png">|}))
       "sharing.media" "lacks og:image:alt, og:image:width, og:image:height"
  && has
       (found ~files (head {|<meta property="og:image" content="https://x.dev/share.png">|}))
       "sharing.card" "no large X card"

let%test "X player cards" =
  has
    (found
       (head
          {|<meta name="twitter:card" content="player"><meta name="twitter:player" content="http://x.dev/play">|}))
    "sharing.x-player" "public absolute https"
  && has
       (found (head {|<meta name="twitter:card" content="player">|}))
       "sharing.x-player" "has no twitter:player:width"
  && has
       (found (head {|<meta name="twitter:card" content="player">|}))
       "sharing.x-player-fallback" "no title"
  && has
       (found (head {|<meta name="twitter:player" content="https://x.dev/play">|}))
       "sharing.x-player-fallback" "without twitter:card=player"

let%test "Discord component embeds" =
  let embed j =
    head
      (Printf.sprintf {|<script id="discord:component-embed" type="application/json">%s</script>|} j)
  in
  let ok =
    {|{"component":{"type":17,"components":[{"type":10,"content":"Hi"},{"type":1,"components":[{"type":2,"style":5,"label":"Open","url":"https://x.dev/p/"}]}]}}|}
  in
  none (found (embed ok)) "sharing.discord"
  && none (found (embed ok)) "sharing.discord-return"
  && has
       (found (embed {|{"component":{"type":17,"components":[{"type":10,"content":"Hi"}]}}|}))
       "sharing.discord-return" "no link button"
  && has
       (found
          (embed
             {|{"component":{"type":17,"components":[{"type":1,"components":[{"type":2,"style":1,"label":"x","url":"https://x.dev/","custom_id":"a"}]}]}}|}))
       "sharing.discord" "style 5"
  && has
       (found (embed {|{"component":{"type":17,"components":[]},"component":1}|}))
       "sharing.discord" "repeats a key"
  && has
       (found
          (head
             {|<link rel="discord:component-embed" type="application/json" href="https://cdn.other.dev/e.json">|}))
       "sharing.discord" "unrelated host"

let%test "Farcaster embeds and Snapchat stickers" =
  let files = [ ("https://x.dev/fc.png", png 1200 800); ("https://x.dev/st.png", png 512 512) ] in
  let fc j = head (Printf.sprintf {|<meta name="fc:miniapp" content='%s'>|} j) in
  none
    (found ~files
       (fc
          {|{"version":"1","imageUrl":"https://x.dev/fc.png","button":{"title":"Play","action":{"type":"launch_miniapp","url":"https://x.dev/p/"}}}|}))
    "sharing.farcaster"
  && has
       (found ~files
          (fc
             {|{"version":1,"imageUrl":"https://x.dev/fc.png","button":{"title":"","action":{"type":"link"}}}|}))
       "sharing.farcaster" "version"
  && has
       (found
          (fc
             {|{"version":"1","imageUrl":"https://cdn.dev/fc.png","button":{"title":"Play","action":{"type":"launch_miniapp"}}}|}))
       "sharing.unchecked" "not a file this site ships"
  && has
       (found ~files (head {|<meta property="snapchat:sticker" content="https://x.dev/st.png">|}))
       "sharing.snapchat" "512x512, not 400x400"
