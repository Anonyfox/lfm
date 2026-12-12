(* concept.fidelity (section 12): the built page holds to its concept.md. The typefaces it sets and
   the colours it shows are the declared ones, it shows as many images as the Imagery table plans, it
   never says what the Copy section avoids and says what it asks for. Read from the computed styles
   of every variant, so a typeface set through a custom property counts where it is used. *)
open Lfm_base
module Color = Lfm_palette.Color
module Stock = Lfm_palette.Stock

let fidelity =
  Rule.define "concept.fidelity" ~severity:Severity.Warning ~fixed:true
    ~help:
      "Warns when the built page drifts from its concept.md: a typeface set on its text that the \
       Type table does not declare, or one it declares that nothing uses; colours outside the \
       declared palette (tints of a declared colour pass, translucent black or white only as \
       shading); fewer images than the Imagery table plans; a phrase the Copy section says to \
       avoid in the page's own copy (quotations exempt); a phrase it says to use that the page \
       never says. The concept is the brief: change it first, with a changelog entry, then the \
       page."
    "The built page holds to its concept: typefaces, palette, imagery and copy."

let rules = [ fidelity ]

(* Keywords and emoji faces, not typefaces anyone declares. *)
let generic =
  [
    "serif";
    "sans-serif";
    "monospace";
    "cursive";
    "fantasy";
    "math";
    "emoji";
    "fangsong";
    "system-ui";
    "ui-serif";
    "ui-sans-serif";
    "ui-monospace";
    "ui-rounded";
    "-apple-system";
    "blinkmacsystemfont";
    "inherit";
    "initial";
    "unset";
    "revert";
    "revert-layer";
    "apple color emoji";
    "segoe ui emoji";
    "noto color emoji";
  ]

(* The typefaces of a font-family stack, normalised; generic families and var() left out. *)
let families stack =
  List.filter_map
    (fun part ->
      let name = Stock.family part in
      if name = "" || String.starts_with ~prefix:"var(" name || List.mem name generic then None
      else Some name)
    (String.split_on_char ',' stack)

(* A colour the palette allows: a declared one in any opacity, a tint close to one, or translucent
   black or white as shading. *)
let declared palette (c : Color.t) =
  (c.alpha < 1. && Color.chroma c < 0.02 && (c.l < 0.05 || c.l > 0.97))
  || List.exists
       (fun p -> Color.distance { c with alpha = 1. } { p with Color.alpha = 1. } < 0.04)
       palette

(* Words for phrase matching: letters, digits and apostrophes, lowercase, straight quotes. *)
let words s =
  let s = Text.replace_all (Utf8.lowercase s) ~sub:"\xe2\x80\x99" ~by:"'" in
  let out = ref [] and b = Buffer.create 16 in
  let flush () =
    if Buffer.length b > 0 then (
      out := Buffer.contents b :: !out;
      Buffer.clear b)
  in
  let n = String.length s in
  let i = ref 0 in
  while !i < n do
    let c = s.[!i] in
    let len =
      if Char.code c < 0x80 then 1
      else if Char.code c < 0xe0 then 2
      else if Char.code c < 0xf0 then 3
      else 4
    in
    let len = min len (n - !i) in
    if Char.code c >= 0x80 || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c = '\'' then
      Buffer.add_string b (String.sub s !i len)
    else flush ();
    i := !i + len
  done;
  flush ();
  Array.of_list (List.rev !out)

(* The phrase's words in order in the text, at most [gap] words apart: German moves verb parts and
   inserts words ("geht nicht mehr auf" is said "geht er seit Tag 3 nicht mehr auf"). *)
let in_order ?(gap = 5) text phrase =
  let ws = words text and want = words phrase in
  let n = Array.length ws and m = Array.length want in
  m > 0
  &&
  let rec from start =
    if start >= n then false
    else if ws.(start) <> want.(0) then from (start + 1)
    else
      let rec next at k =
        if k = m then true
        else
          let rec find j =
            if j >= n || j > at + 1 + gap then None
            else if ws.(j) = want.(k) then Some j
            else find (j + 1)
          in
          match find (at + 1) with Some j -> next j (k + 1) | None -> false
      in
      next start 1 || from (start + 1)
  in
  from 0

(* English inflections of the phrase's last word: plan, plans, planned, planning. *)
let inflections phrase =
  match List.rev (List.filter (( <> ) "") (String.split_on_char ' ' phrase)) with
  | [] -> []
  | last :: before ->
      let last = String.lowercase_ascii last in
      let n = String.length last in
      let vowel c = String.contains "aeiou" c in
      let forms =
        [ last ^ "s"; last ^ "es"; last ^ "ed"; last ^ "ing" ]
        @ (if n > 0 && last.[n - 1] = 'e' then [ last ^ "d"; String.sub last 0 (n - 1) ^ "ing" ]
           else [])
        @ (if n > 0 && last.[n - 1] = 'y' then
             let s = String.sub last 0 (n - 1) in
             [ s ^ "ies"; s ^ "ied" ]
           else [])
        @
        (* A final consonant doubles before ed and ing after one vowel. *)
        if
          n >= 3
          && last.[n - 1] >= 'a'
          && last.[n - 1] <= 'z'
          && (not (String.contains "aeiouwxy" last.[n - 1]))
          && vowel last.[n - 2]
          && not (vowel last.[n - 3])
        then
          let e = String.make 1 last.[n - 1] in
          [ last ^ e ^ "ed"; last ^ e ^ "ing" ]
        else []
      in
      List.map (fun f -> String.concat " " (List.rev (f :: before))) forms

let size_attr v =
  let v = String.trim v in
  let v = if String.ends_with ~suffix:"px" v then String.sub v 0 (String.length v - 2) else v in
  Text.natural v

let fidelity_check =
  Check.page "concept.fidelity"
    ~media:(Check.Screen "paper: printable.look holds the concept's palette and type") [ fidelity ]
    (fun c ->
      match (Ctx.page c).concept with
      | None -> ()
      | Some concept ->
          let d = Ctx.dom c in
          let n = Dom.length d in
          let styled = Styles.available c in
          let shown i =
            (not (Dom.in_template d i))
            && (not (Dom.closed d i))
            &&
            if styled then List.exists (fun v -> Styles.rendered c v i) Styles.all
            else not (Dom.hidden d i)
          in
          let own_text i =
            List.exists
              (function Lfm_html.Html.Text s -> String.trim s <> "" | _ -> false)
              (Dom.children d i)
          in
          (* ── Typefaces ── *)
          let declared_faces = List.sort_uniq compare (List.concat_map families concept.families) in
          let used = Hashtbl.create 16 in
          if styled then
            for i = 0 to n - 1 do
              if shown i && own_text i then
                List.iter
                  (fun f -> if not (Hashtbl.mem used f) then Hashtbl.replace used f i)
                  (families (Styles.get c Styles.phone i Styles.Font_family))
            done;
          if styled && declared_faces <> [] then begin
            Hashtbl.fold (fun f i acc -> (f, i) :: acc) used []
            |> List.sort compare
            |> List.iter (fun (f, i) ->
                if not (List.mem f declared_faces) then
                  Ctx.report c fidelity ~el:i
                    (Printf.sprintf "Typeface %s sets %s but is not declared in concept.md."
                       (Text.quote f) (Dom.label d i))
                    ~fix:
                      "Use the typefaces the concept declares, or add this one to its Type table \
                       with the reason it serves the concept.");
            List.iter
              (fun f ->
                if not (Hashtbl.mem used f) then
                  Ctx.report c fidelity
                    (Printf.sprintf "Typeface %s is declared in concept.md but sets no text."
                       (Text.quote f))
                    ~fix:
                      "Set it where the concept assigns its role, or remove it from the Type table.")
              declared_faces
          end;
          (* ── Palette ── *)
          if styled && concept.colors <> [] then begin
            let undeclared = Hashtbl.create 16 and rows = Hashtbl.create 64 in
            for i = 0 to n - 1 do
              if shown i then
                List.iter
                  (fun v ->
                    let r = Styles.row c v i and foreign = Dom.foreign d i in
                    if
                      Styles.rendered c v i && r >= 0
                      && not (Hashtbl.mem rows (r, foreign, own_text i))
                    then begin
                      Hashtbl.replace rows (r, foreign, own_text i) ();
                      let get p = Styles.get c v i p in
                      let values =
                        (if own_text i then [ get Styles.Color ] else [])
                        @ [
                            get Styles.Background_color;
                            get Styles.Background_image;
                            get Styles.Box_shadow;
                            get Styles.Text_shadow;
                          ]
                        @ (if Value.px0 (get Styles.Border_left_width) > 0. then
                             [ get Styles.Border_left_color ]
                           else [])
                        @ if foreign then [ get Styles.Fill; get Styles.Stroke ] else []
                      in
                      List.iter
                        (fun value ->
                          List.iter
                            (fun (col : Color.t) ->
                              if col.alpha >= 0.05 && not (declared concept.colors col) then
                                let k = Color.to_hex col in
                                match Hashtbl.find_opt undeclared k with
                                | Some (count, el) -> Hashtbl.replace undeclared k (count + 1, el)
                                | None -> Hashtbl.replace undeclared k (1, i))
                            (Color.parse value))
                        values
                    end)
                  Styles.all
            done;
            if Hashtbl.length undeclared > 0 then begin
              let all =
                Hashtbl.fold (fun k (count, el) acc -> (k, count, el) :: acc) undeclared []
                |> List.sort (fun (a, x, _) (b, y, _) ->
                    if x <> y then compare y x else compare a b)
              in
              let shown_list =
                List.filteri (fun k _ -> k < 6) all
                |> List.map (fun (k, _, el) -> Printf.sprintf "%s (%s)" k (Dom.label d el))
              in
              let more = List.length all - 6 in
              Ctx.report c fidelity
                (Printf.sprintf "%d colours are not in the concept palette: %s%s." (List.length all)
                   (String.concat ", " shown_list)
                   (if more > 0 then Printf.sprintf ", %d more" more else ""))
                ~fix:
                  "Use the declared palette roles, or add the colour to the Palette table with its \
                   role and source. Tints of a declared colour pass; translucent black or white \
                   pass only as shading."
            end
          end;
          (* ── Imagery: the distinct images a visitor sees ── *)
          let seen = Hashtbl.create 16 and canvases = ref 0 in
          (* The share image counts as imagery the buyer sees. *)
          List.iter
            (fun k ->
              List.iter
                (fun i ->
                  Hashtbl.replace seen (Option.value ~default:"" (Dom.attr d i "content")) ())
                (Head.meta c k))
            [ "og:image"; "twitter:image" ];
          for i = 0 to n - 1 do
            let name = Dom.name d i in
            if name = "meta" then ()
            else if shown i then begin
              (match name with
              | ("img" | "video") when not (Dom.foreign d i) ->
                  let key =
                    match (Dom.attr d i "src", Dom.attr d i "poster") with
                    | Some s, _ when s <> "" -> s
                    | _, Some p when p <> "" -> p
                    | _ -> "#" ^ string_of_int i
                  in
                  Hashtbl.replace seen key ()
              | "canvas" when not (Dom.foreign d i) -> incr canvases
              | "svg"
                when Dom.foreign d i && (Dom.parent d i < 0 || not (Dom.foreign d (Dom.parent d i)))
                -> (
                  if Dom.has d i "viewBox" || Dom.has d i "width" then
                    match Option.bind (Dom.attr d i "width") size_attr with
                    | Some w when w < 64 -> ()
                    | _ -> Hashtbl.replace seen ("#" ^ string_of_int i) ())
              | _ -> ());
              if styled then
                let bg = Styles.get c Styles.phone i Styles.Background_image in
                let rec urls k =
                  match Text.find ~from:k bg "url(" with
                  | Some j ->
                      let e =
                        Option.value ~default:(String.length bg) (String.index_from_opt bg j ')')
                      in
                      Hashtbl.replace seen ("url:" ^ String.sub bg (j + 4) (e - j - 4)) ();
                      urls (e + 1)
                  | None -> ()
                in
                urls 0
            end
          done;
          let shown_images = Hashtbl.length seen + !canvases in
          if shown_images < concept.imagery then
            Ctx.report c fidelity
              (Printf.sprintf "concept.md plans %d images, but the page shows %s." concept.imagery
                 (if shown_images = 0 then "none" else string_of_int shown_images))
              ~fix:
                "Produce the missing images and place them where the concept gives them a job. An \
                 image that waits for the owner gets an \"Open:\" line in its Imagery row; a \
                 changed plan is changed in concept.md first.";
          (* ── Copy ── *)
          if concept.use <> [] || concept.avoid <> [] then begin
            let own = Array.of_list (Copy_rules.segments d) in
            let all = Copy_rules.segments ~quotes:true d in
            List.iter
              (fun phrase ->
                match
                  Copy_rules.answered c
                    (Copy_engine.bans
                       [ { Copy_engine.phrase; regex = "" } ]
                       (Array.map (fun (s : Copy_rules.segment) -> s.text) own))
                with
                | (_, block, _) :: _ ->
                    Ctx.report c fidelity ~el:own.(block).el
                      (Printf.sprintf "concept.md says to avoid %s; the page uses it."
                         (Text.quote phrase))
                      ~fix:
                        "Say it in the buyers' words the Copy section gives; quotes of real buyers \
                         in <blockquote> or <q> are exempt."
                | [] -> ())
              concept.avoid;
            let english =
              let l = String.lowercase_ascii (Copy_rules.page_language c) in
              l = "en" || String.starts_with ~prefix:"en-" l
            in
            List.iter
              (fun phrase ->
                let says (s : Copy_rules.segment) =
                  in_order s.text phrase
                  || (english && List.exists (in_order s.text) (inflections phrase))
                in
                if not (List.exists says all) then
                  let near =
                    List.find_map
                      (fun (s : Copy_rules.segment) ->
                        List.find_opt (in_order s.text) (inflections phrase))
                      all
                  in
                  Ctx.report c fidelity
                    (Printf.sprintf "concept.md says to use %s; the page never does."
                       (Text.quote phrase))
                    ~fix:
                      ("Use the buyers' phrase where it fits the section's job, or change the Copy \
                        section if the decision changed."
                      ^
                      match near with
                      | Some f when not english ->
                          Printf.sprintf " Near match: %s; inflections count only on English pages."
                            (Text.quote f)
                      | _ -> ""))
              concept.use
          end)

let checks = [ fidelity_check ]

(* ── Tests ── *)

let%fixture held ?(families = [ "Recursive, system-ui, sans-serif" ])
    ?(colors = [ "#1b1f2a"; "#f3f4f6"; "#e8a33d" ]) ?(imagery = 0) ?(use = []) ?(avoid = []) body =
  let html =
    {|<!doctype html><html lang="en"><head><style>:root{--display:Recursive, system-ui, sans-serif}
      body{background:#1b1f2a;color:#f3f4f6;font-family:var(--display)} a{color:#e8a33d}</style></head><body>|}
    ^ body ^ "</body></html>"
  in
  let p = Probe.page ~styled:true html in
  let p =
    {
      p with
      concept = Some { colors = List.filter_map Color.hex colors; families; imagery; use; avoid };
    }
  in
  List.map (fun (d : Diagnostic.t) -> d.message) (Engine.run (Engine.plan checks) p)

let%fixture says ms part = List.exists (fun m -> Text.contains m part) ms

let%test
    "a page set in its declared face and palette holds to its concept [budget 400ms: styled pages]"
    =
  held "<main><h1>Rota</h1><p>Count the nights. <a href=\"/kit/\">The kit</a></p></main>" = []

let%test
    "an undeclared face, an unused declared face and an undeclared colour are named [budget 400ms: \
     styled pages]" =
  says
    (held ~families:[ "Fraunces, serif" ] "<main><p>Text</p></main>")
    "Typeface \"recursive\" sets"
  && says
       (held ~families:[ "Fraunces, serif" ] "<main><p>Text</p></main>")
       "\"fraunces\" is declared in concept.md but sets no text"
  && says
       (held "<main><p style=\"color:#2563eb\">Blue</p></main>")
       "colours are not in the concept palette: #2563eb"
  && held
       "<main><p style=\"color:rgba(255,255,255,.6)\">Muted</p><p \
        style=\"color:#f3f4f680\">Faded</p></main>"
     = []

let%test "planned images the page does not show [budget 400ms: styled pages]" =
  says
    (held ~imagery:2
       "<main><p>Rota</p><img src=\"a.jpg\" alt=\"A\" width=\"10\" height=\"10\"></main>")
    "plans 2 images, but the page shows 1"
  && held ~imagery:1
       "<main><p>Rota</p><img src=\"a.jpg\" alt=\"A\" width=\"10\" height=\"10\"></main>"
     = []

let%test
    "copy: an avoided phrase outside quotations, a used phrase in any inflection [budget 400ms: \
     styled pages]" =
  says
    (held ~avoid:[ "self care" ] "<main><p>Some self care for nights.</p></main>")
    "says to avoid \"self care\""
  && held ~avoid:[ "self care" ]
       "<main><blockquote><p>Some self care helps.</p></blockquote></main>"
     = []
  && says
       (held ~use:[ "zombie day" ] "<main><p>After the nights.</p></main>")
       "says to use \"zombie day\""
  && held ~use:[ "plan your week" ] "<main><p>Then plan your whole week.</p></main>" = []
  && held ~use:[ "rota plan" ] "<main><p>The rota planned for you.</p></main>" = []
