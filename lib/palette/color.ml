(* Colours in OKLab, ported from Go lfm's internal/color with the same matrices and tolerances. *)
type t = { l : float; a : float; b : float; alpha : float }

let of_srgb r g b alpha =
  let lin c = if c <= 0.04045 then c /. 12.92 else Float.pow ((c +. 0.055) /. 1.055) 2.4 in
  let r = lin r and g = lin g and b = lin b in
  let l = Float.cbrt (Float.fma 0.0514459929 b (Float.fma 0.5363325363 g (0.4122214708 *. r))) in
  let m = Float.cbrt (Float.fma 0.1073969566 b (Float.fma 0.6806995451 g (0.2119034982 *. r))) in
  let s = Float.cbrt (Float.fma 0.6299787005 b (Float.fma 0.2817188376 g (0.0883024619 *. r))) in
  {
    l = Float.fma (-0.0040720468) s (Float.fma 0.7936177850 m (0.2104542553 *. l));
    a = Float.fma 0.4505937099 s (Float.fma (-2.4285922050) m (1.9779984951 *. l));
    b = Float.fma (-0.8086757660) s (Float.fma 0.7827717662 m (0.0259040371 *. l));
    alpha;
  }

let white = of_srgb 1. 1. 1. 1.
let chroma c = Float.hypot c.a c.b

let hue c =
  let h = Float.atan2 c.b c.a *. 180. /. Float.pi in
  if h < 0. then h +. 360. else h

let distance x y =
  let dl = x.l -. y.l and da = x.a -. y.a and db = x.b -. y.b in
  Float.sqrt (Float.fma db db (Float.fma da da (dl *. dl)))

let over c backdrop =
  if c.alpha >= 1. then c
  else
    let k = c.alpha in
    let mix x y = Float.fma y (1. -. k) (x *. k) in
    { l = mix c.l backdrop.l; a = mix c.a backdrop.a; b = mix c.b backdrop.b; alpha = 1. }

let linear c =
  let l = Float.fma 0.2158037573 c.b (Float.fma 0.3963377774 c.a c.l) in
  let m = Float.fma (-0.0638541728) c.b (Float.fma (-0.1055613458) c.a c.l) in
  let s = Float.fma (-1.2914855480) c.b (Float.fma (-0.0894841775) c.a c.l) in
  let l = l *. l *. l and m = m *. m *. m and s = s *. s *. s in
  ( Float.fma 0.2309699292 s (Float.fma (-3.3077115913) m (4.0767416621 *. l)),
    Float.fma (-0.3413193965) s (Float.fma 2.6097574011 m (-1.2684380046 *. l)),
    Float.fma 1.7076147010 s (Float.fma (-0.7034186147) m (-0.0041960863 *. l)) )

(* [linear]'s arithmetic written out, so no tuple of floats is made for it. *)
let luminance c =
  let l = Float.fma 0.2158037573 c.b (Float.fma 0.3963377774 c.a c.l) in
  let m = Float.fma (-0.0638541728) c.b (Float.fma (-0.1055613458) c.a c.l) in
  let s = Float.fma (-1.2914855480) c.b (Float.fma (-0.0894841775) c.a c.l) in
  let l = l *. l *. l and m = m *. m *. m and s = s *. s *. s in
  let clamp v = Float.max 0. (Float.min 1. v) in
  (0.2126 *. clamp (Float.fma 0.2309699292 s (Float.fma (-3.3077115913) m (4.0767416621 *. l))))
  +. (0.7152 *. clamp (Float.fma (-0.3413193965) s (Float.fma 2.6097574011 m (-1.2684380046 *. l))))
  +. (0.0722 *. clamp (Float.fma 1.7076147010 s (Float.fma (-0.7034186147) m (-0.0041960863 *. l))))

let ratio x y =
  let hi = Float.max x y and lo = Float.min x y in
  (hi +. 0.05) /. (lo +. 0.05)

let contrast x y = ratio (luminance x) (luminance y)

let to_hex c =
  let r, g, b = linear c in
  let byte v =
    let v = if v <= 0.0031308 then v *. 12.92 else (1.055 *. Float.pow v (1. /. 2.4)) -. 0.055 in
    Float.to_int (Float.round (Float.max 0. (Float.min 1. v) *. 255.))
  in
  Printf.sprintf "#%02x%02x%02x" (byte r) (byte g) (byte b)

let warm_light c =
  c.alpha > 0.
  &&
  let c = over c white in
  let ch = chroma c and h = hue c in
  c.l >= 0.88 && ch >= 0.004 && ch <= 0.045 && h >= 45. && h <= 115.

let is_hex c = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')

let hex h =
  let h = if String.starts_with ~prefix:"#" h then String.sub h 1 (String.length h - 1) else h in
  let h =
    match String.length h with
    | 3 | 4 -> String.concat "" (List.init (String.length h) (fun i -> String.make 2 h.[i]))
    | _ -> h
  in
  if (String.length h <> 6 && String.length h <> 8) || not (String.for_all is_hex h) then None
  else
    let byte k = float_of_int (int_of_string ("0x" ^ String.sub h k 2)) /. 255. in
    Some (of_srgb (byte 0) (byte 2) (byte 4) (if String.length h = 8 then byte 6 else 1.))

(* The named colours that matter for page design; others are rare in authored styles. *)
let named =
  [
    ("black", "000000");
    ("white", "ffffff");
    ("red", "ff0000");
    ("green", "008000");
    ("blue", "0000ff");
    ("yellow", "ffff00");
    ("orange", "ffa500");
    ("purple", "800080");
    ("gray", "808080");
    ("grey", "808080");
    ("beige", "f5f5dc");
    ("ivory", "fffff0");
    ("oldlace", "fdf5e6");
    ("linen", "faf0e6");
    ("floralwhite", "fffaf0");
    ("cornsilk", "fff8dc");
    ("antiquewhite", "faebd7");
    ("seashell", "fff5ee");
    ("silver", "c0c0c0");
    ("navy", "000080");
    ("teal", "008080");
    ("maroon", "800000");
    ("olive", "808000");
    ("lime", "00ff00");
    ("aqua", "00ffff");
    ("fuchsia", "ff00ff");
    ("rebeccapurple", "663399");
  ]

(* A colour function's arguments: [rgb(1, 2, 3)], [oklch(0.5 0.2 270 / 0.5)]. *)
let func name args =
  let f =
    String.split_on_char ' ' (String.map (fun c -> if c = ',' || c = '/' then ' ' else c) args)
    |> List.filter (( <> ) "")
  in
  let num s scale =
    if String.ends_with ~suffix:"%" s then
      Option.map
        (fun v -> v /. 100. *. scale)
        (float_of_string_opt (String.sub s 0 (String.length s - 1)))
    else
      float_of_string_opt
        (if String.ends_with ~suffix:"deg" s then String.sub s 0 (String.length s - 3) else s)
  in
  match f with
  | x :: y :: z :: rest -> (
      let alpha =
        match rest with
        | a :: _ -> ( match num a 1. with Some a -> Float.max 0. (Float.min 1. a) | None -> 1.)
        | [] -> 1.
      in
      let three sx sy sz k =
        match (num x sx, num y sy, num z sz) with Some x, Some y, Some z -> k x y z | _ -> None
      in
      match name with
      | "rgb" | "rgba" ->
          three 255. 255. 255. (fun r g b ->
              Some (of_srgb (r /. 255.) (g /. 255.) (b /. 255.) alpha))
      | "hsl" | "hsla" ->
          three 1. 100. 100. (fun h s l ->
              let s = s /. 100. and l = l /. 100. in
              let k n = Float.rem (n +. (h /. 30.)) 12. in
              let a = s *. Float.min l (1. -. l) in
              let ch n =
                l -. (a *. Float.max (-1.) (Float.min (Float.min (k n -. 3.) (9. -. k n)) 1.))
              in
              Some (of_srgb (ch 0.) (ch 8.) (ch 4.) alpha))
      | "oklch" ->
          three 1. 0.4 1. (fun l c h ->
              let l = if (not (String.ends_with ~suffix:"%" x)) && l > 1. then l /. 100. else l in
              let r = h *. Float.pi /. 180. in
              Some { l; a = c *. Float.cos r; b = c *. Float.sin r; alpha })
      | "oklab" -> three 1. 0.4 0.4 (fun l a b -> Some { l; a; b; alpha })
      | _ -> None)
  | _ -> None

let ident c = c = '-' || c = '_' || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')

let parse v =
  let s = String.lowercase_ascii v in
  let n = String.length s in
  let out = ref [] in
  let i = ref 0 in
  while !i < n do
    let c = s.[!i] in
    if c = '#' then begin
      let j = ref (!i + 1) in
      while !j < n && is_hex s.[!j] do
        incr j
      done;
      Option.iter (fun c -> out := c :: !out) (hex (String.sub s !i (!j - !i)));
      i := !j
    end
    else if c >= 'a' && c <= 'z' && (!i = 0 || not (ident s.[!i - 1])) then begin
      let j = ref !i in
      while !j < n && ident s.[!j] do
        incr j
      done;
      let word = String.sub s !i (!j - !i) in
      if !j < n && s.[!j] = '(' then
        match word with
        | "rgb" | "rgba" | "hsl" | "hsla" | "oklch" | "oklab" | "url" | "var" | "env" | "attr" -> (
            match String.index_from_opt s !j ')' with
            | None -> i := n
            | Some e ->
                Option.iter
                  (fun c -> out := c :: !out)
                  (func word (String.sub s (!j + 1) (e - !j - 1)));
                i := e + 1)
        (* Gradients and other functions hold colours among their arguments. *)
        | _ -> i := !j + 1
      else begin
        (if word = "transparent" then out := { white with alpha = 0. } :: !out
         else
           match List.assoc_opt word named with
           | Some h -> Option.iter (fun c -> out := c :: !out) (hex h)
           | None -> ());
        i := !j
      end
    end
    else incr i
  done;
  List.rev !out

(* ── Tests ── *)

let%fixture near x y = Float.abs (x -. y) < 0.01

let%test "computed colours parse to OKLab: sRGB, oklch, gradients and shadows" =
  let indigo = Option.get (hex "#6366f1") in
  (match parse "rgb(99, 102, 241)" with [ c ] -> distance c indigo < 0.001 | _ -> false)
  && (match parse "oklch(0.585 0.233 277.117 / 0.5)" with
    | [ c ] -> near c.l 0.585 && near (chroma c) 0.233 && near (hue c) 277.117 && c.alpha = 0.5
    | _ -> false)
  && List.length
       (parse "linear-gradient(to right, rgb(99, 102, 241), oklch(0.606 0.25 292.717) 40%)")
     = 2
  && (match parse "rgba(0, 0, 0, 0.1) 0px 4px 6px -1px" with [ c ] -> c.alpha = 0.1 | _ -> false)
  && parse "url(a.png) currentcolor none var(--x)" = []
  && (match parse "transparent" with [ c ] -> c.alpha = 0. | _ -> false)
  && distance (List.hd (parse "hsl(0 100% 50%)")) (List.hd (parse "red")) < 0.001

let%test "contrast is WCAG 2: black on white is 21" =
  near (contrast white (Option.get (hex "000"))) 21.
  && near (contrast white white) 1.
  && contrast (Option.get (hex "#767676")) white > 4.5
  && to_hex (Option.get (hex "#fdf6e3")) = "#fdf6e3"
  && to_hex white = "#ffffff"
