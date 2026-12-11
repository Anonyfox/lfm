(* Ported from Go lfm's internal/stock: the same lists, so a page fails here where it failed there. *)
type named = { name : string; color : Color.t }

let accents =
  let hex (name, v) = { name = name ^ " " ^ v; color = Option.get (Color.hex v) } in
  let oklch (name, v) = { name = name ^ " " ^ v; color = List.hd (Color.parse v) } in
  List.map hex
    [ ("Tailwind indigo-400", "#818cf8"); ("Tailwind indigo-500", "#6366f1");
      ("Tailwind indigo-600", "#4f46e5"); ("Tailwind indigo-700", "#4338ca");
      ("Tailwind violet-400", "#a78bfa"); ("Tailwind violet-500", "#8b5cf6");
      ("Tailwind violet-600", "#7c3aed"); ("Tailwind violet-700", "#6d28d9");
      ("Tailwind purple-400", "#c084fc"); ("Tailwind purple-500", "#a855f7");
      ("Tailwind purple-600", "#9333ea"); ("Tailwind purple-700", "#7e22ce");
      ("Bootstrap primary blue", "#0d6efd") ]
  @ List.map oklch
      [ ("Tailwind v4 indigo-400", "oklch(67.3% 0.182 276.935)");
        ("Tailwind v4 indigo-500", "oklch(58.5% 0.233 277.117)");
        ("Tailwind v4 indigo-600", "oklch(51.1% 0.262 276.966)");
        ("Tailwind v4 indigo-700", "oklch(45.7% 0.24 277.023)");
        ("Tailwind v4 violet-400", "oklch(70.2% 0.183 293.541)");
        ("Tailwind v4 violet-500", "oklch(60.6% 0.25 292.717)");
        ("Tailwind v4 violet-600", "oklch(54.1% 0.281 293.009)");
        ("Tailwind v4 violet-700", "oklch(49.1% 0.27 292.581)");
        ("Tailwind v4 purple-400", "oklch(71.4% 0.203 305.504)");
        ("Tailwind v4 purple-500", "oklch(62.7% 0.265 303.9)");
        ("Tailwind v4 purple-600", "oklch(55.8% 0.288 302.321)");
        ("Tailwind v4 purple-700", "oklch(49.6% 0.265 301.924)") ]
[@@ocamlformat "disable"]

let nearest ?(limit = 0.02) set c = List.find_opt (fun n -> Color.distance c n.color < limit) set

let purpleish c =
  let h = Color.hue c in
  Color.chroma c >= 0.12 && h >= 270. && h <= 330. && c.l > 0.3 && c.l < 0.85

let window_controls =
  List.map
    (List.map (fun (name, v) -> { name; color = Option.get (Color.hex v) }))
    [
      [ ("red", "#ff5f56"); ("red", "#ff5f57") ];
      [ ("yellow", "#ffbd2e"); ("yellow", "#febc2e") ];
      [ ("green", "#27c93f"); ("green", "#28c840") ];
    ]

let family name =
  String.lowercase_ascii
    (String.trim (String.map (fun c -> if c = '"' || c = '\'' then ' ' else c) name))

let first_family list =
  match String.index_opt list ',' with
  | Some k -> family (String.sub list 0 k)
  | None -> family list

let set l =
  let t = Hashtbl.create (List.length l) in
  List.iter (fun k -> Hashtbl.replace t k ()) l;
  fun name -> Hashtbl.mem t (family name)

let generic_sans_list =
    [ "inter"; "roboto"; "arial"; "poppins"; "geist"; "system-ui"; "-apple-system";
      "blinkmacsystemfont"; "sans-serif"; "manrope"; "dm sans"; "plus jakarta sans"; "open sans";
      "montserrat"; "lato" ]
[@@ocamlformat "disable"]

let generic_sans = set generic_sans_list

(* Playfair Display joined 2026-12-11: the stock "elegant serif", picked by a codex run told to
   choose below a tenth of a generator's probability. *)
let display_list =
    [ "space grotesk"; "instrument serif"; "fraunces"; "syne"; "geist"; "clash display";
      "cabinet grotesk"; "satoshi"; "general sans"; "playfair display" ]
[@@ocamlformat "disable"]

let display = set display_list

let mono_list =
    [ "monospace"; "ui-monospace"; "menlo"; "monaco"; "consolas"; "sf mono"; "jetbrains mono";
      "ibm plex mono"; "space mono"; "courier"; "courier new"; "roboto mono"; "fira code";
      "fira mono"; "dm mono"; "geist mono"; "chivo mono"; "source code pro"; "berkeley mono";
      "commit mono"; "martian mono" ]
[@@ocamlformat "disable"]

let mono = set mono_list

(* shadcn/ui's untouched theme values. Plain white and black are left out: they say nothing. *)
let kit_tokens =
  set
    [ (* v3, slate *)
      "222.2 84% 4.9%"; "222.2 47.4% 11.2%"; "210 40% 98%"; "210 40% 96.1%"; "215.4 16.3% 46.9%";
      "214.3 31.8% 91.4%"; "0 84.2% 60.2%"; "212.7 26.8% 83.9%"; "217.2 32.6% 17.5%";
      (* v3, zinc *)
      "240 10% 3.9%"; "240 5.9% 10%"; "0 0% 98%"; "240 4.8% 95.9%"; "240 3.8% 46.1%";
      "240 5.9% 90%"; "240 3.7% 15.9%"; "240 5% 64.9%";
      (* v4, neutral oklch *)
      "oklch(0.145 0 0)"; "oklch(0.205 0 0)"; "oklch(0.985 0 0)"; "oklch(0.97 0 0)";
      "oklch(0.556 0 0)"; "oklch(0.922 0 0)"; "oklch(0.708 0 0)"; "oklch(0.269 0 0)";
      "oklch(0.439 0 0)"; "oklch(0.577 0.245 27.325)"; "oklch(0.704 0.191 22.216)" ]
[@@ocamlformat "disable"]

let kit_token v =
  kit_tokens
    (String.concat " "
       (List.filter (( <> ) "")
          (String.split_on_char ' ' (String.map (function '\t' | '\n' -> ' ' | c -> c) v))))

(* Placeholder services and stock-photo hosts (section 13): stand-in faces and photos. *)
let hosts =
  [ "pravatar.cc"; "randomuser.me"; "ui-avatars.com"; "picsum.photos"; "placehold.co";
    "placehold.it"; "placeholder.com"; "dummyimage.com"; "unsplash.it"; "unsplash.com";
    "thispersondoesnotexist"; "pexels.com"; "shutterstock.com"; "istockphoto.com" ]
[@@ocamlformat "disable"]

let stand_in_host v =
  let v = String.lowercase_ascii v in
  List.find_opt (Lfm_base.Text.contains v) hosts

(* ── Tests ── *)

let%test "stock accents match across notations; near colours do not" =
  nearest accents (Option.get (Color.hex "#6366f1")) <> None
  && nearest accents (List.hd (Color.parse "rgb(79, 70, 229)")) <> None
  && nearest accents (List.hd (Color.parse "oklch(0.541 0.281 293.009)")) <> None
  && nearest accents (Option.get (Color.hex "#5b6b8c")) = None
  && purpleish (Option.get (Color.hex "#a855f7"))
  && not (purpleish (Option.get (Color.hex "#3b82f6")))

let%test "families, kit tokens and stand-in hosts" =
  first_family "\"Plus Jakarta Sans\", Inter, sans-serif" = "plus jakarta sans"
  && generic_sans "Inter" && display "Fraunces" && mono "JetBrains Mono"
  && (not (generic_sans "Source Serif 4"))
  && kit_token " 222.2  84% 4.9% " && kit_token "oklch(0.145 0 0)"
  && (not (kit_token "0 0% 100%"))
  && stand_in_host "https://i.pravatar.cc/150?u=a" = Some "pravatar.cc"
  && stand_in_host "url(\"https://images.unsplash.com/photo-1\")" = Some "unsplash.com"
  && stand_in_host "/img/team.jpg" = None

let families = generic_sans_list @ display_list @ mono_list
