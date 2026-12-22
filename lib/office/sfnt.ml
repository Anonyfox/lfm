(* Ported from Go lfm's internal/typeface Read (which leaned on golang.org/x/image/font/sfnt): the
   same fields, thresholds and sample, read by our own bounded walk of the tables lfm needs. *)

type slot = Regular | Bold | Italic | Bold_italic

let slot_name = function
  | Regular -> "Regular"
  | Bold -> "Bold"
  | Italic -> "Italic"
  | Bold_italic -> "BoldItalic"

let slot_of ~weight ~italic =
  match (weight >= 600, italic) with
  | true, true -> Bold_italic
  | true, false -> Bold
  | false, true -> Italic
  | false, false -> Regular

(* Runs: code points [starts.(i)] to [ends.(i)] map to glyphs [glyphs.(i)] upwards. *)
type cmap = { starts : int array; ends : int array; glyphs : int array }

type face = {
  family : string;
  weight : int;
  italic : bool;
  slot : slot;
  embeddable : bool;
  variable : bool;
  units_per_em : int;
  win_ascent : int;
  win_descent : int;
  natural : float;
  typo : float;
  serif : bool;
  avg_char : float;
  tabular_digits : bool;
  cmap : cmap;
  num_glyphs : int;
  advances : int array;
  tabular : (int * int) list;
}

exception Bad of string

let bad s = raise (Bad s)
let u8 b k = Char.code (String.unsafe_get b k)
let u16 b k = (u8 b k lsl 8) lor u8 b (k + 1)
let s16 b k = (u16 b k lxor 0x8000) - 0x8000
let u32 b k = (u16 b k lsl 16) lor u16 b (k + 2)

(* A table is an (offset, length) view of the file, checked once when the directory is read; every
   read inside it is checked against its length by [need]. *)
type table = { off : int; len : int }

let need t k n what =
  if k < 0 || n < 0 || k + n > t.len then bad ("the font's " ^ what ^ " is cut off")

let directory b =
  let n = String.length b in
  if n < 12 then bad "the file is too short for a font";
  (match String.sub b 0 4 with
  | "\x00\x01\x00\x00" | "true" | "OTTO" -> ()
  | "ttcf" -> bad "a font collection holds several faces; ship each face as its own file"
  | "wOFF" | "wOF2" -> bad "a web font; ship the TrueType or OpenType file"
  | _ -> bad "not a TrueType or OpenType font");
  let count = u16 b 4 in
  if 12 + (16 * count) > n then bad "the font's table directory is cut off";
  let tables = Hashtbl.create count in
  for i = 0 to count - 1 do
    let r = 12 + (16 * i) in
    let tag = String.sub b r 4 and off = u32 b (r + 8) and len = u32 b (r + 12) in
    if off + len > n then bad ("the font's " ^ tag ^ " table is cut off");
    if not (Hashtbl.mem tables tag) then Hashtbl.add tables tag { off; len }
  done;
  tables

(* ── name ── *)

let mac_roman =
  [| 0x00C4; 0x00C5; 0x00C7; 0x00C9; 0x00D1; 0x00D6; 0x00DC; 0x00E1; 0x00E0; 0x00E2; 0x00E4; 0x00E3;
     0x00E5; 0x00E7; 0x00E9; 0x00E8; 0x00EA; 0x00EB; 0x00ED; 0x00EC; 0x00EE; 0x00EF; 0x00F1; 0x00F3;
     0x00F2; 0x00F4; 0x00F6; 0x00F5; 0x00FA; 0x00F9; 0x00FB; 0x00FC; 0x2020; 0x00B0; 0x00A2; 0x00A3;
     0x00A7; 0x2022; 0x00B6; 0x00DF; 0x00AE; 0x00A9; 0x2122; 0x00B4; 0x00A8; 0x2260; 0x00C6; 0x00D8;
     0x221E; 0x00B1; 0x2264; 0x2265; 0x00A5; 0x00B5; 0x2202; 0x2211; 0x220F; 0x03C0; 0x222B; 0x00AA;
     0x00BA; 0x03A9; 0x00E6; 0x00F8; 0x00BF; 0x00A1; 0x00AC; 0x221A; 0x0192; 0x2248; 0x2206; 0x00AB;
     0x00BB; 0x2026; 0x00A0; 0x00C0; 0x00C3; 0x00D5; 0x0152; 0x0153; 0x2013; 0x2014; 0x201C; 0x201D;
     0x2018; 0x2019; 0x00F7; 0x25CA; 0x00FF; 0x0178; 0x2044; 0x20AC; 0x2039; 0x203A; 0xFB01; 0xFB02;
     0x2021; 0x00B7; 0x201A; 0x201E; 0x2030; 0x00C2; 0x00CA; 0x00C1; 0x00CB; 0x00C8; 0x00CD; 0x00CE;
     0x00CF; 0x00CC; 0x00D3; 0x00D4; 0xF8FF; 0x00D2; 0x00DA; 0x00DB; 0x00D9; 0x0131; 0x02C6; 0x02DC;
     0x00AF; 0x02D8; 0x02D9; 0x02DA; 0x00B8; 0x02DD; 0x02DB; 0x02C7 |]
[@@ocamlformat "disable"]

let add_cp buf cp =
  let cp = if Uchar.is_valid cp then cp else 0xFFFD in
  Buffer.add_utf_8_uchar buf (Uchar.of_int cp)

let utf16be b off len =
  let buf = Buffer.create len in
  let rec go k =
    if k + 1 < off + len then begin
      let w = u16 b k in
      if w >= 0xD800 && w < 0xDC00 && k + 3 < off + len then begin
        let lo = u16 b (k + 2) in
        if lo >= 0xDC00 && lo < 0xE000 then begin
          add_cp buf (0x10000 + ((w - 0xD800) lsl 10) + (lo - 0xDC00));
          go (k + 4)
        end
        else (
          add_cp buf 0xFFFD;
          go (k + 2))
      end
      else (
        add_cp buf w;
        go (k + 2))
    end
  in
  go off;
  Buffer.contents buf

let roman b off len =
  let buf = Buffer.create len in
  for k = off to off + len - 1 do
    let c = u8 b k in
    add_cp buf (if c < 0x80 then c else mac_roman.(c - 0x80))
  done;
  Buffer.contents buf

(* The name [id]: Windows Unicode in US English, any Windows Unicode, the Unicode platform, then Mac
   Roman; a name that is not there or not readable is "". *)
let name b (t : table) id =
  if t.len < 6 then ""
  else
    let count = u16 b (t.off + 2) and strings = u16 b (t.off + 4) in
    let best = ref None and rank = ref max_int in
    for i = 0 to count - 1 do
      let r = 6 + (12 * i) in
      if r + 12 <= t.len then begin
        let r = t.off + r in
        let platform = u16 b r and encoding = u16 b (r + 2) and lang = u16 b (r + 4) in
        if u16 b (r + 6) = id then begin
          let len = u16 b (r + 8) and off = strings + u16 b (r + 10) in
          let rk =
            match (platform, encoding) with
            | 3, (0 | 1 | 10) -> if lang = 0x409 then 0 else 1
            | 0, _ -> 2
            | 1, 0 -> 3
            | _ -> max_int
          in
          if rk < !rank && off + len <= t.len then begin
            rank := rk;
            best := Some (rk, t.off + off, len)
          end
        end
      end
    done;
    match !best with
    | None -> ""
    | Some (3, off, len) -> String.trim (roman b off len)
    | Some (_, off, len) -> String.trim (utf16be b off len)

(* ── cmap ── *)

(* Runs are gathered as (start, end, first glyph) with glyph 0 left out, then sorted and clipped so
   no two overlap: the first subtable entry for a code point wins, as a lookup in order would. *)
let runs_of list =
  let a = Array.of_list list in
  Array.stable_sort (fun (s1, _, _) (s2, _, _) -> compare s1 s2) a;
  let starts = ref [] and ends = ref [] and glyphs = ref [] and last = ref (-1) in
  Array.iter
    (fun (s, e, g) ->
      let s, g = if s <= !last then (!last + 1, g + (!last + 1 - s)) else (s, g) in
      if s <= e then begin
        starts := s :: !starts;
        ends := e :: !ends;
        glyphs := g :: !glyphs;
        last := e
      end)
    a;
  let arr l = Array.of_list (List.rev l) in
  { starts = arr !starts; ends = arr !ends; glyphs = arr !glyphs }

(* Collects runs of consecutive glyphs from a per-code-point map, leaving out glyph 0. *)
let collector () =
  let acc = ref [] and run = ref None in
  let flush () =
    Option.iter (fun r -> acc := r :: !acc) !run;
    run := None
  in
  let add c g =
    match !run with
    | Some (s, e, g0) when g <> 0 && c = e + 1 && g = g0 + (c - s) -> run := Some (s, c, g0)
    | _ ->
        flush ();
        if g <> 0 then run := Some (c, c, g)
  in
  let finish () =
    flush ();
    !acc
  in
  (add, finish)

(* Code points a format 4 table may make us visit one by one (its glyph-array segments); beyond that
   overlapping segments would turn a small file into unbounded work. *)
let visit_budget = 0x20000

let format4 b (t : table) sub =
  need t sub 14 "cmap";
  let seg = u16 b (t.off + sub + 6) / 2 in
  let ends_at = sub + 14 in
  let starts_at = ends_at + (2 * seg) + 2 in
  let deltas_at = starts_at + (2 * seg) and ranges_at = starts_at + (4 * seg) in
  need t ranges_at (2 * seg) "cmap";
  let add, finish = collector () in
  let direct = ref [] and visits = ref 0 in
  for i = 0 to seg - 1 do
    let e = u16 b (t.off + ends_at + (2 * i))
    and s = u16 b (t.off + starts_at + (2 * i))
    and delta = u16 b (t.off + deltas_at + (2 * i))
    and ro = u16 b (t.off + ranges_at + (2 * i)) in
    if s <= e then
      if ro = 0 then begin
        (* Glyphs count up from (s + delta) mod 65536; where they wrap, glyph 0 is skipped. *)
        let g0 = (s + delta) land 0xFFFF in
        let wrap = s + (0x10000 - g0) in
        if g0 = 0 then (if s < e then direct := (s + 1, e, 1) :: !direct)
        else if wrap > e then direct := (s, e, g0) :: !direct
        else begin
          direct := (s, wrap - 1, g0) :: !direct;
          if wrap < e then direct := (wrap + 1, e, 1) :: !direct
        end
      end
      else begin
        visits := !visits + (e - s + 1);
        if !visits > visit_budget then bad "the font's cmap is too large";
        for c = s to e do
          let at = ranges_at + (2 * i) + ro + (2 * (c - s)) in
          let g = if at + 2 <= t.len then u16 b (t.off + at) else 0 in
          add c (if g = 0 then 0 else (g + delta) land 0xFFFF)
        done
      end
  done;
  List.rev_append !direct (finish ())

let format12 b (t : table) sub =
  need t sub 16 "cmap";
  let groups = u32 b (t.off + sub + 12) in
  if groups > (t.len - sub - 16) / 12 then bad "the font's cmap is cut off";
  let acc = ref [] in
  for i = 0 to groups - 1 do
    let r = t.off + sub + 16 + (12 * i) in
    let s = u32 b r and e = u32 b (r + 4) and g = u32 b (r + 8) in
    let e = min e 0x10FFFF in
    (* A group starting at glyph 0 draws from its second code point on. *)
    let s, g = if g = 0 then (s + 1, 1) else (s, g) in
    if s <= e then acc := (s, e, g) :: !acc
  done;
  !acc

(* The widest Unicode subtable Go's reader takes: format 12 for the full range, else format 4. *)
let cmap b (t : table) =
  need t 0 4 "cmap";
  let count = u16 b (t.off + 2) in
  need t 4 (8 * count) "cmap";
  let best = ref None in
  for i = 0 to count - 1 do
    let r = t.off + 4 + (8 * i) in
    let platform = u16 b r and encoding = u16 b (r + 2) and sub = u32 b (r + 4) in
    if sub + 2 <= t.len then begin
      let format = u16 b (t.off + sub) in
      let width =
        match (platform, encoding, format) with
        | 0, (4 | 6), 12 | 3, 10, 12 -> 4
        | 0, (0 | 1 | 2 | 3), 4 | 3, 1, 4 -> 2
        | _ -> 0
      in
      match !best with
      | Some (w, _, _) when w >= width -> ()
      | _ -> if width > 0 then best := Some (width, format, sub)
    end
  done;
  match !best with
  | Some (_, 12, sub) -> runs_of (format12 b t sub)
  | Some (_, _, sub) -> runs_of (format4 b t sub)
  | None -> bad "the font has no Unicode character map"

let lookup c (m : cmap) =
  let rec go lo hi =
    if lo >= hi then 0
    else
      let mid = (lo + hi) / 2 in
      if c < m.starts.(mid) then go lo mid
      else if c > m.ends.(mid) then go (mid + 1) hi
      else m.glyphs.(mid) + (c - m.starts.(mid))
  in
  go 0 (Array.length m.starts)

(* ── tabular figures ── *)

(* Where a coverage table lists a glyph. Its entries are sorted, so a search bounds the work. *)
let coverage b (t : table) at g =
  need t at 4 "GSUB";
  let format = u16 b (t.off + at) and count = u16 b (t.off + at + 2) in
  let size = if format = 1 then 2 else 6 in
  need t (at + 4) (size * count) "GSUB";
  let entry i k = u16 b (t.off + at + 4 + (size * i) + k) in
  let rec go lo hi =
    if lo >= hi then None
    else
      let mid = (lo + hi) / 2 in
      let first = entry mid 0 in
      let last = if format = 1 then first else entry mid 2 in
      if g < first then go lo mid
      else if g > last then go (mid + 1) hi
      else Some (if format = 1 then mid else entry mid 4 + (g - first))
  in
  if format = 1 || format = 2 then go 0 count else None

(* What one single-substitution subtable makes of a glyph. *)
let substitute b (t : table) at g =
  need t at 6 "GSUB";
  let u k = u16 b (t.off + at + k) in
  match coverage b t (at + u 2) g with
  | None -> None
  | Some i -> (
      match u 0 with
      | 1 -> Some ((g + u 4) land 0xFFFF)
      | 2 when i < u 4 ->
          need t (at + 6 + (2 * i)) 2 "GSUB";
          Some (u (6 + (2 * i)))
      | _ -> None)

(* The single substitutions of the font's first [tnum] feature, extension lookups followed: the
   subtables of each of its lookups. No more of either than a real font has. *)
let tnum b (t : table) =
  let u k =
    need t k 2 "GSUB";
    u16 b (t.off + k)
  in
  let upto n = List.init (min n 32) Fun.id in
  let features = u 6 and lookups = u 8 in
  let rec feature i =
    if i >= u features then []
    else
      let r = features + 2 + (6 * i) in
      need t r 6 "GSUB";
      if String.sub b (t.off + r) 4 = "tnum" then
        let f = features + u (r + 4) in
        List.map (fun k -> u (f + 4 + (2 * k))) (upto (u (f + 2)))
      else feature (i + 1)
  in
  List.filter_map
    (fun l ->
      if l >= u lookups then None
      else
        let at = lookups + u (lookups + 2 + (2 * l)) in
        let sub k = at + u (at + 6 + (2 * k)) in
        match u at with
        | 1 -> Some (List.map sub (upto (u (at + 4))))
        | 7 ->
            Some
              (List.filter_map
                 (fun k ->
                   let s = sub k in
                   if u (s + 2) = 1 then Some (s + (u (s + 4) lsl 16) + u (s + 6)) else None)
                 (upto (u (at + 4))))
        | _ -> None)
    (feature 0)

(* The printable ASCII characters [tnum] sets in another glyph, with that glyph. A table that does
   not read is a font without the feature: programs draw the plain figures then. *)
let tabular_of b tables glyph =
  match Hashtbl.find_opt tables "GSUB" with
  | None -> []
  | Some t -> (
      try
        let lookups = tnum b t in
        List.filter_map
          (fun c ->
            let g = glyph c in
            let set =
              List.fold_left
                (fun g subs ->
                  Option.value (List.find_map (fun s -> substitute b t s g) subs) ~default:g)
                g lookups
            in
            if g = 0 || set = g then None else Some (c, set))
          (if lookups = [] then [] else List.init 95 (fun i -> 32 + i))
      with Bad _ -> [])

(* ── the face ── *)

let sample =
  "the quick brown fox jumps over the lazy dog and then rests in the shade; eine Vorlage, die sich \
   leicht bearbeiten lässt, spart Zeit beim Schreiben, Planen und Drucken. "

let table tables tag min what =
  match Hashtbl.find_opt tables tag with
  | Some t when t.len >= min -> t
  | _ -> bad ("the font has no " ^ what ^ " table")

let parse b =
  let tables = directory b in
  let head = table tables "head" 54 "head" in
  let os2 = table tables "OS/2" 78 "OS/2" in
  let hhea = table tables "hhea" 36 "hhea" in
  let maxp = table tables "maxp" 6 "maxp" in
  let hmtx = table tables "hmtx" 0 "hmtx" in
  let upem = u16 b (head.off + 18) in
  if upem = 0 then bad "the font's units per em are 0";
  let num_glyphs = u16 b (maxp.off + 4) in
  let metrics = min (u16 b (hhea.off + 34)) num_glyphs in
  if metrics = 0 && num_glyphs > 0 then bad "the font's horizontal metrics are empty";
  need hmtx 0 (4 * metrics) "hmtx";
  let advances = Array.init metrics (fun i -> u16 b (hmtx.off + (4 * i))) in
  let o k = os2.off + k in
  let weight = u16 b (o 4) and fs_type = u16 b (o 8) and fs_selection = u16 b (o 62) in
  let italic = fs_selection land 1 <> 0 in
  let fclass = u8 b (o 30) and pan0 = u8 b (o 32) and pan1 = u8 b (o 33) in
  let win_ascent = u16 b (o 74) and win_descent = u16 b (o 76) in
  let fu = float_of_int upem in
  let map = cmap b (table tables "cmap" 4 "cmap") in
  let advance_of g =
    if g = 0 || g >= num_glyphs then None
    else Some (float_of_int advances.(min g (metrics - 1)) /. fu)
  in
  let total = ref 0. and n = ref 0 in
  let rec walk i =
    if i < String.length sample then begin
      let d = String.get_utf_8_uchar sample i in
      (match advance_of (lookup (Uchar.to_int (Uchar.utf_decode_uchar d)) map) with
      | Some a ->
          total := !total +. a;
          incr n
      | None -> ());
      walk (i + Uchar.utf_decode_length d)
    end
  in
  walk 0;
  let digit c = advance_of (lookup (Char.code c) map) in
  let tabular_digits =
    match digit '0' with
    | Some a0 when a0 > 0. -> String.for_all (fun c -> digit c = Some a0) "123456789"
    | _ -> false
  in
  let family =
    match Hashtbl.find_opt tables "name" with
    | None -> ""
    | Some t -> ( match name b t 16 with "" -> name b t 1 | f -> f)
  in
  {
    family;
    weight;
    italic;
    slot = slot_of ~weight ~italic;
    (* Restricted licence embedding (0x0002) forbids it; bitmap-only (0x0200) is useless. *)
    embeddable = fs_type land 0x0002 = 0 && fs_type land 0x0200 = 0;
    variable = Hashtbl.mem tables "fvar";
    units_per_em = upem;
    win_ascent;
    win_descent;
    natural = float_of_int (win_ascent + win_descent) /. fu;
    typo = float_of_int (s16 b (o 68) - s16 b (o 70) + s16 b (o 72)) /. fu;
    (* The family class says serif or sans; without one, PANOSE's serif style does. *)
    serif = (fclass >= 1 && fclass <= 7) || (fclass = 0 && pan0 = 2 && pan1 >= 2 && pan1 <= 10);
    avg_char = (if !n > 0 then !total /. float_of_int !n else 0.);
    tabular_digits;
    cmap = map;
    num_glyphs;
    advances;
    tabular = tabular_of b tables (fun c -> lookup c map);
  }

let read b = try Ok (parse b) with Bad s -> Error s

let table_bytes b tag =
  try
    match Hashtbl.find_opt (directory b) tag with
    | Some t -> Ok (String.sub b t.off t.len)
    | None -> Error ("the font has no " ^ tag ^ " table")
  with Bad s -> Error s

let name_string b id =
  try match Hashtbl.find_opt (directory b) "name" with Some t -> name b t id | None -> ""
  with Bad _ -> ""

let glyph f u = lookup (Uchar.to_int u) f.cmap
let covers f u = glyph f u <> 0

let advance ?(tabular = false) f u =
  let fu = float_of_int f.units_per_em and m = Array.length f.advances in
  let of_glyph g =
    if g = 0 || g >= f.num_glyphs || m = 0 then None
    else Some (float_of_int f.advances.(min g (m - 1)) /. fu)
  in
  let set = if tabular then List.assoc_opt (Uchar.to_int u) f.tabular else None in
  match of_glyph (match set with Some g -> g | None -> glyph f u) with
  | Some a -> a
  | None -> Option.value (of_glyph (lookup (Char.code 'M') f.cmap)) ~default:0.6

(* ── embedding ── *)

let font_key name =
  let x = Digestif.SHA256.(to_hex (digest_string ("lfm-font:" ^ name))) in
  let x = String.uppercase_ascii (String.sub x 0 32) in
  Printf.sprintf "{%s-%s-%s-%s-%s}" (String.sub x 0 8) (String.sub x 8 4) (String.sub x 12 4)
    (String.sub x 16 4) (String.sub x 20 12)

let hex_value = function
  | '0' .. '9' as c -> Some (Char.code c - 48)
  | 'a' .. 'f' as c -> Some (Char.code c - 87)
  | 'A' .. 'F' as c -> Some (Char.code c - 55)
  | _ -> None

(* Go decoded the key with hex.DecodeString and used it when exactly 16 bytes came out: the pairs
   before the first invalid one, so a trailing odd digit or bad pair after 16 good ones still
   counts. *)
let key_bytes key =
  let s = String.concat "" (String.split_on_char '-' key) in
  let s = String.concat "" (String.split_on_char '{' s) in
  let s = String.concat "" (String.split_on_char '}' s) in
  let pair i =
    match (hex_value s.[2 * i], hex_value s.[(2 * i) + 1]) with
    | Some h, Some l -> Some ((h lsl 4) lor l)
    | _ -> None
  in
  let rec go i acc =
    if i >= String.length s / 2 then List.rev acc
    else match pair i with Some v -> go (i + 1) (v :: acc) | None -> List.rev acc
  in
  match go 0 [] with raw when List.length raw = 16 -> Some (Array.of_list raw) | _ -> None

let obfuscate ~key data =
  match key_bytes key with
  | None -> data
  | Some raw ->
      let out = Bytes.of_string data in
      for i = 0 to min 32 (Bytes.length out) - 1 do
        Bytes.set_uint8 out i (Bytes.get_uint8 out i lxor raw.(15 - (i mod 16)))
      done;
      Bytes.unsafe_to_string out

(* ── Tests ── *)

let%fixture font name =
  let path =
    if name = "Go-Regular" then "../spreadsheet/data/fonts/Go-Regular.bin"
    else "../book/data/fonts/" ^ name ^ ".bin"
  in
  Option.get (Lfm_base.Fs.read path)

let%fixture face name = Result.get_ok (read (font name))

(* The offset of a table in a font file, and a copy with its 16-bit field at [k] set. *)
let%fixture offset data tag =
  let rec go i =
    let r = 12 + (16 * i) in
    if String.sub data r 4 = tag then u32 data (r + 8) else go (i + 1)
  in
  go 0

let%fixture set16 data k v =
  let b = Bytes.of_string data in
  Bytes.set_uint16_be b k v;
  Bytes.to_string b

let%fixture retag data from into =
  let rec go i =
    let r = 12 + (16 * i) in
    if String.sub data r 4 = from then (
      let b = Bytes.of_string data in
      Bytes.blit_string into 0 b r 4;
      Bytes.to_string b)
    else go (i + 1)
  in
  go 0

let%test "Lora's four faces read as Go read them" =
  List.for_all
    (fun (file, weight, italic, slot, avg) ->
      let f = face file in
      f.family = "Lora" && f.weight = weight && f.italic = italic && f.slot = slot && f.embeddable
      && (not f.variable) && f.natural = 1.5 && f.typo = 1.28 && (not f.serif)
      && (not f.tabular_digits) && f.units_per_em = 1000
      && Float.abs (f.avg_char -. avg) < 1e-12)
    [
      ("Lora-Regular", 400, false, Regular, 0.46040476190476187);
      ("Lora-Bold", 700, false, Bold, 0.47397619047619016);
      ("Lora-Italic", 400, true, Italic, 0.44493452380952342);
      ("Lora-BoldItalic", 700, true, Bold_italic, 0.45034523809523819);
    ]

(* fontTools reads the same: every tabular figure 650 units, the period and the comma 325. *)
let%test "Lora's tabular figures share a width its plain ones do not have" =
  List.for_all
    (fun name ->
      let f = face name in
      let set c = advance ~tabular:true f (Uchar.of_char c) in
      String.for_all (fun c -> set c = 0.65) "0123456789"
      && set '.' = 0.325
      && set ',' = 0.325
      && set 'A' = advance f (Uchar.of_char 'A')
      && advance f (Uchar.of_char '1') < 0.41)
    [ "Lora-Regular"; "Lora-Bold" ]

let%test "Go Regular has tabular digits and Go's line" =
  let f = face "Go-Regular" in
  f.family = "Go" && f.tabular_digits && f.natural = 1.15576171875
  && Float.abs (f.avg_char -. 0.44476318359375) < 1e-12

let%test "slot thresholds" =
  List.for_all
    (fun (weight, italic, want) -> slot_of ~weight ~italic = want)
    [
      (100, false, Regular);
      (500, false, Regular);
      (599, true, Italic);
      (600, false, Bold);
      (900, false, Bold);
      (600, true, Bold_italic);
    ]
  && List.map slot_name [ Regular; Bold; Italic; Bold_italic ]
     = [ "Regular"; "Bold"; "Italic"; "BoldItalic" ]

let%test "embedding bits" =
  let data = font "Lora-Regular" in
  let at = offset data "OS/2" + 8 in
  List.for_all
    (fun (fs, want) -> (Result.get_ok (read (set16 data at fs))).embeddable = want)
    [ (0, true); (0x0004, true); (0x0008, true); (0x0002, false); (0x0200, false); (0x0208, false) ]

let%test "an fvar table makes a face variable" =
  (Result.get_ok (read (retag (font "Lora-Regular") "gasp" "fvar"))).variable

let%test "what is not a face is an error" =
  let data = font "Lora-Regular" in
  List.for_all
    (fun d -> Result.is_error (read d))
    [ ""; "this is not a font file at all"; String.sub data 0 400; retag data "head" "heaX" ]
  && read "ttcf\x00\x01\x00\x00\x00\x00\x00\x01"
     = Error "a font collection holds several faces; ship each face as its own file"

let%test "coverage: Latin, German and the euro, not CJK or emoji" =
  let f = face "Lora-Regular" in
  let has c = covers f (Uchar.of_int c) in
  List.for_all has [ 0x41; 0x61; 0xE4; 0xDF; 0x20AC; 0x2022; 0x2014 ]
  && (not (has 0x4E2D))
  && (not (has 0x1F389))
  && advance f (Uchar.of_int 0x4E2D) = advance f (Uchar.of_char 'M')
  && advance f (Uchar.of_char 'i') < advance f (Uchar.of_char 'M')

let%test "the font key is Go's" =
  font_key "Lora" = "{293D0A59-340F-2BDF-C072-617BC8BEF4B5}"
  && font_key {|Fira & "Sans"|} = "{3F0A1CC4-80FE-A5F5-BA59-3AF5B153F1DB}"

let%test "obfuscation is an involution over the first 32 bytes" =
  let data = font "Lora-Regular" and key = "{6C2A1F8E-3B4D-4E5F-9A0B-1C2D3E4F5A6B}" in
  let once = obfuscate ~key data in
  String.sub once 0 32 <> String.sub data 0 32
  && String.sub once 32 (String.length data - 32) = String.sub data 32 (String.length data - 32)
  && obfuscate ~key once = data

let%test "obfuscation XORs with the reversed key" =
  let out = obfuscate ~key:"00112233-4455-6677-8899-AABBCCDDEEFF" (String.make 40 '\000') in
  List.for_all (fun i -> Char.code out.[i] = 0xFF - (0x11 * (i mod 16))) (List.init 32 Fun.id)
  && String.sub out 32 8 = String.make 8 '\000'

let%test "bad keys leave the data alone; short data is still obfuscated" =
  List.for_all (fun key -> obfuscate ~key "short" = "short") [ ""; "nothex"; "{0011}" ]
  &&
  let got = obfuscate ~key:"{6C2A1F8E-3B4D-4E5F-9A0B-1C2D3E4F5A6B}" "short" in
  String.length got = 5 && got <> "short"

let%prop "any bytes give a face or an error, never an exception [budget 300ms: 600 files]" =
  let data = font "Lora-Regular" in
  let open Fennec_hunt_prop.Gen in
  let heads = oneof_list [ "\x00\x01\x00\x00"; "OTTO"; "true"; "" ] in
  let random = map2 ( ^ ) heads string in
  (* Lora with a stretch overwritten or cut: reaches the table parsers, not just the directory. *)
  let mutated =
    map3
      (fun at junk cut ->
        let at = at mod String.length data in
        let b = Bytes.of_string data in
        Bytes.blit_string junk 0 b at (min (String.length junk) (Bytes.length b - at));
        Bytes.sub_string b 0 (max 0 (Bytes.length b - cut)))
      nat string
      (oneof_list [ 0; 0; 1; 1000; 100_000 ])
  in
  Fennec_hunt_prop.forall ~count:600
    (oneof [ random; mutated ])
    (fun d ->
      match read d with
      | Error _ -> true
      | Ok f ->
          ignore (covers f (Uchar.of_char 'A'), advance ~tabular:true f (Uchar.of_char '7'));
          true)
