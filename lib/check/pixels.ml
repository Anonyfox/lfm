(* What a painted page looks like, counted from its pixels (design.machine, section 13): the colours
   it spends, where its colour concentrates, smooth ramps and soft blobs, flat surfaces and empty
   stretches. Pure arithmetic over RGB rows; the painter makes them (Lfm_native.Paint, [`Rgb]). *)

type t = { width : int; height : int; rgb : string; masked : Bytes.t }

let v ?(skip = []) ~width ~height rgb =
  if String.length rgb < width * height * 3 then invalid_arg "Pixels.v: too few bytes"
  else begin
    (* Nothing skipped, no mask: [skipped] reads an empty one as nothing masked. *)
    let masked = if skip = [] then Bytes.empty else Bytes.make (width * height) '\000' in
    List.iter
      (fun (x, y, w, h) ->
        for j = max 0 y to min (height - 1) (y + h - 1) do
          for i = max 0 x to min (width - 1) (x + w - 1) do
            Bytes.unsafe_set masked ((j * width) + i) '\001'
          done
        done)
      skip;
    { width; height; rgb; masked }
  end

let[@inline] skipped t x y =
  Bytes.length t.masked > 0 && Bytes.unsafe_get t.masked ((y * t.width) + x) = '\001'

let[@inline] get t x y k = Char.code (String.unsafe_get t.rgb ((((y * t.width) + x) * 3) + k))

(* Hue in degrees, saturation and value, each from 0 to 1 (HSV): the reference [hsv_into] is
   checked against. *)
let%fixture hsv r g b =
  let r = float r /. 255. and g = float g /. 255. and b = float b /. 255. in
  let mx = Float.max r (Float.max g b) and mn = Float.min r (Float.min g b) in
  let d = mx -. mn in
  let h =
    if d = 0. then 0.
    else if mx = r then 60. *. Float.rem (((g -. b) /. d) +. 6.) 6.
    else if mx = g then 60. *. (((b -. r) /. d) +. 2.)
    else 60. *. (((r -. g) /. d) +. 4.)
  in
  (h, (if mx = 0. then 0. else d /. mx), mx)

(* Relative lightness, 0 to 1 (Rec. 709 weights on the encoded values: a fast proxy). *)
let[@inline] light r g b =
  ((0.2126 *. float r) +. (0.7152 *. float g) +. (0.0722 *. float b)) /. 255.

(* [hsv] written into a record of floats (stored unboxed): the per-pixel loops read a colour's
   hue, saturation and value without allocating a tuple and three floats for it. *)
type hsv_out = { mutable h : float; mutable s : float; mutable v : float }

let hsv_into o r g b =
  let r = float r /. 255. and g = float g /. 255. and b = float b /. 255. in
  let mx = Float.max r (Float.max g b) and mn = Float.min r (Float.min g b) in
  let d = mx -. mn in
  o.h <-
    (if d = 0. then 0.
     else if mx = r then 60. *. Float.rem (((g -. b) /. d) +. 6.) 6.
     else if mx = g then 60. *. (((b -. r) /. d) +. 2.)
     else 60. *. (((r -. g) /. d) +. 4.));
  o.s <- (if mx = 0. then 0. else d /. mx);
  o.v <- mx

type colour = {
  saturated : float;  (** Share of pixels with saturation over 0.25 and value over 0.2. *)
  hue_entropy : float;  (** Bits, over 12 hue bins of the saturated pixels; 0 with none. *)
  violet_blue : float;  (** Share of the saturated pixels between 200° and 290°. *)
  mean_saturation : float;
  ground : float;  (** The median lightness. *)
  dark : float;  (** Share of pixels darker than 0.2. *)
  palette : int;  (** Colours (4 bits a channel) that cover 0.5 % of the page or more. *)
}

type acc = { mutable ssum : float; mutable s : float }

let colour t =
  let n = ref 0 in
  for y' = 0 to (t.height - 1) / 2 do
    let y = 2 * y' in
    for x' = 0 to (t.width - 1) / 2 do
      let x = 2 * x' in
      if not (skipped t x y) then incr n
    done
  done;
  let n = !n in
  if n = 0 then
    {
      saturated = 0.;
      hue_entropy = 0.;
      violet_blue = 0.;
      mean_saturation = 0.;
      ground = 1.;
      dark = 0.;
      palette = 0;
    }
  else begin
    let bins = Array.make 12 0 and sat = ref 0 and vb = ref 0 and dark = ref 0 in
    let lights = Array.make 256 0 in
    let counts = Array.make 4096 0 in
    (* A page is long runs of one colour: each colour is classified once per run, and nothing is
       allocated per pixel. [acc] holds the sum of saturations, [c] the last colour's class. *)
    let acc = { ssum = 0.; s = 0. } and c = { h = 0.; s = 0.; v = 0. } in
    let last = ref (-1) and bin = ref (-1) and vbc = ref false and dk = ref false and li = ref 0 in
    for y' = 0 to (t.height - 1) / 2 do
      let y = 2 * y' in
      for x' = 0 to (t.width - 1) / 2 do
        let x = 2 * x' in
        if not (skipped t x y) then begin
          let o = ((y * t.width) + x) * 3 in
          let r = Char.code (String.unsafe_get t.rgb o)
          and g = Char.code (String.unsafe_get t.rgb (o + 1))
          and b = Char.code (String.unsafe_get t.rgb (o + 2)) in
          let rgb = (r lsl 16) lor (g lsl 8) lor b in
          if rgb <> !last then begin
            last := rgb;
            hsv_into c r g b;
            acc.s <- c.s;
            bin := if c.s > 0.25 && c.v > 0.2 then min 11 (int_of_float (c.h /. 30.)) else -1;
            vbc := !bin >= 0 && c.h >= 200. && c.h <= 290.;
            let l = light r g b in
            dk := l < 0.2;
            li := min 255 (int_of_float (l *. 255.))
          end;
          acc.ssum <- acc.ssum +. acc.s;
          if !bin >= 0 then begin
            incr sat;
            bins.(!bin) <- bins.(!bin) + 1;
            if !vbc then incr vb
          end;
          if !dk then incr dark;
          lights.(!li) <- lights.(!li) + 1;
          let key = ((r lsr 4) lsl 8) lor ((g lsr 4) lsl 4) lor (b lsr 4) in
          counts.(key) <- counts.(key) + 1
        end
      done
    done;
    let ssum = ref acc.ssum in
    let fn = float n in
    let entropy =
      if !sat = 0 then 0.
      else
        Array.fold_left
          (fun e c ->
            if c = 0 then e
            else
              let p = float c /. float !sat in
              e -. (p *. Float.log2 p))
          0. bins
    in
    let median =
      let half = n / 2 and acc = ref 0 and k = ref 0 in
      while !k < 255 && !acc + lights.(!k) <= half do
        acc := !acc + lights.(!k);
        incr k
      done;
      float !k /. 255.
    in
    let palette =
      Array.fold_left (fun m c -> if float c >= 0.005 *. fn then m + 1 else m) 0 counts
    in
    {
      saturated = float !sat /. fn;
      hue_entropy = entropy;
      violet_blue = (if !sat = 0 then 0. else float !vb /. float !sat);
      mean_saturation = !ssum /. fn;
      ground = median;
      dark = float !dark /. fn;
      palette;
    }
  end

type surface = {
  flat : float;  (** Share of blocks of one colour. *)
  ramps : float;  (** Share of blocks that are smooth ramps between two colours (gradients). *)
  blobs : float;
      (** Share of blocks that are smooth, saturated and unlike the ground (soft orbs). *)
  empty_rows : float;  (** Share of rows with no ink: one colour edge to edge. *)
}

(* Every second pixel each way is counted: a share needs no more, and a page is many pixels.

   Blocks of [b] pixels: each block's corner means, its mean, and how far its pixels stray from a
   bilinear blend of the corners. A flat block strays little and its corners agree; a ramp strays
   little and its corners differ; a blob is a ramp of saturated colour. *)
let surface ?(b = 8) t ~ground =
  let bw = t.width / b and bh = t.height / b in
  if bw = 0 || bh = 0 then { flat = 0.; ramps = 0.; blobs = 0.; empty_rows = 0. }
  else begin
    let flat = ref 0 and ramps = ref 0 and blobs = ref 0 and counted = ref 0 in
    let mean x0 y0 w h k =
      let s = ref 0 in
      for y = y0 to y0 + h - 1 do
        for x = x0 to x0 + w - 1 do
          s := !s + get t x y k
        done
      done;
      float !s /. float (w * h)
    in
    let q = max 1 (b / 4) in
    (* The four corners' means, three channels each: corner [n] (x from bit 0, y from bit 1),
       channel [k] at [3n + k]. One array for every block. *)
    let c = Array.make 12 0. in
    let hs = { h = 0.; s = 0.; v = 0. } in
    for j = 0 to bh - 1 do
      for i = 0 to bw - 1 do
        let x0 = i * b and y0 = j * b in
        let touched = ref false in
        for y = y0 to y0 + b - 1 do
          for x = x0 to x0 + b - 1 do
            if skipped t x y then touched := true
          done
        done;
        if not !touched then begin
          incr counted;
          for n = 0 to 3 do
            let cx = x0 + (n land 1 * (b - q)) and cy = y0 + ((n lsr 1) * (b - q)) in
            for k = 0 to 2 do
              let s = ref 0 in
              for y = cy to cy + q - 1 do
                for x = cx to cx + q - 1 do
                  s := !s + get t x y k
                done
              done;
              c.((3 * n) + k) <- float !s /. float (q * q)
            done
          done;
          let stray = ref 0. in
          for y' = 0 to (b - 1) / 2 do
            let y = 2 * y' in
            for x' = 0 to (b - 1) / 2 do
              let x = 2 * x' in
              let fx = float x /. float (b - 1) and fy = float y /. float (b - 1) in
              for k = 0 to 2 do
                let blend =
                  (c.(k) *. (1. -. fx) *. (1. -. fy))
                  +. (c.(3 + k) *. fx *. (1. -. fy))
                  +. (c.(6 + k) *. (1. -. fx) *. fy)
                  +. (c.(9 + k) *. fx *. fy)
                in
                stray := !stray +. Float.abs (float (get t (x0 + x) (y0 + y) k) -. blend)
              done
            done
          done;
          let stray = !stray /. float (b / 2 * (b / 2) * 3) in
          let spread =
            let d a b =
              Float.abs (c.(3 * a) -. c.(3 * b))
              +. Float.abs (c.((3 * a) + 1) -. c.((3 * b) + 1))
              +. Float.abs (c.((3 * a) + 2) -. c.((3 * b) + 2))
            in
            Float.max (d 0 3) (d 1 2)
          in
          if stray < 2.5 then
            if spread < 3. then incr flat
            else if spread >= 6. then begin
              incr ramps;
              let r = mean x0 y0 b b 0 and g = mean x0 y0 b b 1 and bl = mean x0 y0 b b 2 in
              hsv_into hs (int_of_float r) (int_of_float g) (int_of_float bl);
              if
                hs.s > 0.3 && hs.v > 0.25
                && Float.abs (light (int_of_float r) (int_of_float g) (int_of_float bl) -. ground)
                   > 0.08
              then incr blobs
            end
        end
      done
    done;
    let empty = ref 0 in
    for y = 0 to t.height - 1 do
      let r0 = get t 0 y 0 and g0 = get t 0 y 1 and b0 = get t 0 y 2 in
      let same = ref true and x = ref 1 in
      while !same && !x < t.width do
        if
          skipped t !x y
          || abs (get t !x y 0 - r0) + abs (get t !x y 1 - g0) + abs (get t !x y 2 - b0) > 12
        then same := false;
        incr x
      done;
      if !same then incr empty
    done;
    let blocks = float (max 1 !counted) in
    {
      flat = float !flat /. blocks;
      ramps = float !ramps /. blocks;
      blobs = float !blobs /. blocks;
      empty_rows = float !empty /. float t.height;
    }
  end

(* A perceptual hash: the 8×8 lowest frequencies of a 32×32 grey copy, each above or below their
   median (design.cross-page). *)
let phash t ~x ~y ~w ~h =
  let n = 32 in
  let grey = Array.make_matrix n n 0. in
  if w <= 0 || h <= 0 then 0L
  else begin
    for j = 0 to n - 1 do
      for i = 0 to n - 1 do
        let sx = x + (i * w / n) and sy = y + (j * h / n) in
        let sx = min (t.width - 1) (max 0 sx) and sy = min (t.height - 1) (max 0 sy) in
        grey.(j).(i) <- light (get t sx sy 0) (get t sx sy 1) (get t sx sy 2)
      done
    done;
    let pi = Float.pi in
    let cos_table =
      Array.init 8 (fun u ->
          Array.init n (fun x -> Float.cos (float ((2 * x) + 1) *. float u *. pi /. float (2 * n))))
    in
    let coeffs = Array.make 64 0. in
    for v = 0 to 7 do
      for u = 0 to 7 do
        let s = ref 0. in
        for yy = 0 to n - 1 do
          for xx = 0 to n - 1 do
            s := !s +. (grey.(yy).(xx) *. cos_table.(u).(xx) *. cos_table.(v).(yy))
          done
        done;
        coeffs.((v * 8) + u) <- !s
      done
    done;
    (* The DC term says only how light the whole is: left out of the median. *)
    let sorted = Array.sub coeffs 1 63 in
    Array.sort compare sorted;
    let median = sorted.(31) in
    let h = ref 0L in
    Array.iteri (fun k c -> if c > median then h := Int64.logor !h (Int64.shift_left 1L k)) coeffs;
    !h
  end

let distance a b =
  let x = ref (Int64.logxor a b) and n = ref 0 in
  while !x <> 0L do
    x := Int64.logand !x (Int64.sub !x 1L);
    incr n
  done;
  !n

(* ── Tests ── *)

let%fixture solid w h (r, g, b) =
  v ~width:w ~height:h
    (String.init (w * h * 3) (fun i -> Char.chr (match i mod 3 with 0 -> r | 1 -> g | _ -> b)))

let%fixture ramp w h =
  v ~width:w ~height:h
    (String.init
       (w * h * 3)
       (fun i ->
         let x = i / 3 mod w in
         Char.chr (match i mod 3 with 0 -> 90 + (x * 60 / w) | 1 -> 60 | _ -> 200 + (x * 50 / w))))

let%test "colour: a white page spends no colour; a violet ramp spends violet" =
  let w = colour (solid 40 40 (255, 255, 255)) in
  let r = colour (ramp 64 64) in
  w.saturated = 0. && w.ground > 0.99 && w.palette = 1 && r.saturated > 0.9 && r.violet_blue > 0.9

let%test "surface: flat is flat, a ramp is a ramp and a saturated blob, white rows are empty" =
  let w = surface (solid 64 64 (255, 255, 255)) ~ground:1. in
  let r = surface (ramp 64 64) ~ground:1. in
  w.flat = 1. && w.empty_rows = 1. && r.ramps > 0.9 && r.blobs > 0.9 && r.empty_rows = 0.

let%test "phash: the same picture is 0 apart, a different one far" =
  let a = ramp 64 64 and b = solid 64 64 (255, 255, 255) in
  let ha = phash a ~x:0 ~y:0 ~w:64 ~h:64 in
  distance ha ha = 0 && distance ha (phash b ~x:0 ~y:0 ~w:64 ~h:64) > 6

let%test "media left out: a photo on a white page spends no colour" =
  let w = 64 and h = 64 in
  let rgb =
    String.init
      (w * h * 3)
      (fun i ->
        let p = i / 3 in
        let x = p mod w and y = p / w in
        if x < 32 && y < 32 then Char.chr (match i mod 3 with 0 -> 200 | 1 -> 40 | _ -> 40)
        else '\255')
  in
  (colour (v ~width:w ~height:h rgb)).saturated > 0.2
  && (colour (v ~skip:[ (0, 0, 32, 32) ] ~width:w ~height:h rgb)).saturated = 0.
  && (surface (v ~skip:[ (0, 0, 32, 32) ] ~width:w ~height:h rgb) ~ground:1.).flat = 1.

(* The plain form colour had before it skipped repeated colours: the fast one must agree exactly. *)
let%fixture colour_reference t =
  let n = ref 0 in
  for y' = 0 to (t.height - 1) / 2 do
    let y = 2 * y' in
    for x' = 0 to (t.width - 1) / 2 do
      let x = 2 * x' in
      if not (skipped t x y) then incr n
    done
  done;
  let n = !n in
  if n = 0 then
    {
      saturated = 0.;
      hue_entropy = 0.;
      violet_blue = 0.;
      mean_saturation = 0.;
      ground = 1.;
      dark = 0.;
      palette = 0;
    }
  else begin
    let bins = Array.make 12 0 and sat = ref 0 and vb = ref 0 and ssum = ref 0. and dark = ref 0 in
    let lights = Array.make 256 0 in
    let counts = Array.make 4096 0 in
    for y' = 0 to (t.height - 1) / 2 do
      let y = 2 * y' in
      for x' = 0 to (t.width - 1) / 2 do
        let x = 2 * x' in
        if not (skipped t x y) then begin
          let r = get t x y 0 and g = get t x y 1 and b = get t x y 2 in
          let h, s, v = hsv r g b in
          ssum := !ssum +. s;
          if s > 0.25 && v > 0.2 then begin
            incr sat;
            bins.(min 11 (int_of_float (h /. 30.))) <- bins.(min 11 (int_of_float (h /. 30.))) + 1;
            if h >= 200. && h <= 290. then incr vb
          end;
          let l = light r g b in
          if l < 0.2 then incr dark;
          lights.(min 255 (int_of_float (l *. 255.))) <-
            lights.(min 255 (int_of_float (l *. 255.))) + 1;
          let key = ((r lsr 4) lsl 8) lor ((g lsr 4) lsl 4) lor (b lsr 4) in
          counts.(key) <- counts.(key) + 1
        end
      done
    done;
    let fn = float n in
    let entropy =
      if !sat = 0 then 0.
      else
        Array.fold_left
          (fun e c ->
            if c = 0 then e
            else
              let p = float c /. float !sat in
              e -. (p *. Float.log2 p))
          0. bins
    in
    let median =
      let half = n / 2 and acc = ref 0 and k = ref 0 in
      while !k < 255 && !acc + lights.(!k) <= half do
        acc := !acc + lights.(!k);
        incr k
      done;
      float !k /. 255.
    in
    let palette =
      Array.fold_left (fun m c -> if float c >= 0.005 *. fn then m + 1 else m) 0 counts
    in
    {
      saturated = float !sat /. fn;
      hue_entropy = entropy;
      violet_blue = (if !sat = 0 then 0. else float !vb /. float !sat);
      mean_saturation = !ssum /. fn;
      ground = median;
      dark = float !dark /. fn;
      palette;
    }
  end

let%test
    "colour: classifying each run of one colour once changes no number [budget 200ms: 300 random \
     pages]" =
  let rng = Random.State.make [| 7 |] in
  List.for_all
    (fun _ ->
      let w = 1 + Random.State.int rng 40 and h = 1 + Random.State.int rng 40 in
      let palette =
        Array.init
          (1 + Random.State.int rng 6)
          (fun _ -> String.init 3 (fun _ -> Char.chr (Random.State.int rng 256)))
      in
      let b = Buffer.create (w * h * 3) in
      let cur = ref palette.(0) in
      for _ = 1 to w * h do
        if Random.State.int rng 5 = 0 then
          cur := palette.(Random.State.int rng (Array.length palette));
        Buffer.add_string b !cur
      done;
      let skip =
        if Random.State.bool rng then [ (Random.State.int rng w, Random.State.int rng h, 5, 5) ]
        else []
      in
      let px = v ~skip ~width:w ~height:h (Buffer.contents b) in
      colour px = colour_reference px)
    (List.init 300 Fun.id)

(* The block statistics as first written, allocating per block: [surface] must count the same. *)
let%fixture surface_reference ?(b = 8) t ~ground =
  let bw = t.width / b and bh = t.height / b in
  if bw = 0 || bh = 0 then { flat = 0.; ramps = 0.; blobs = 0.; empty_rows = 0. }
  else begin
    let flat = ref 0 and ramps = ref 0 and blobs = ref 0 and counted = ref 0 in
    let mean x0 y0 w h k =
      let s = ref 0 in
      for y = y0 to y0 + h - 1 do
        for x = x0 to x0 + w - 1 do
          s := !s + get t x y k
        done
      done;
      float !s /. float (w * h)
    in
    let q = max 1 (b / 4) in
    for j = 0 to bh - 1 do
      for i = 0 to bw - 1 do
        let x0 = i * b and y0 = j * b in
        let touched = ref false in
        for y = y0 to y0 + b - 1 do
          for x = x0 to x0 + b - 1 do
            if skipped t x y then touched := true
          done
        done;
        if not !touched then begin
          incr counted;
          let corner cx cy k = mean (x0 + (cx * (b - q))) (y0 + (cy * (b - q))) q q k in
          let c = Array.init 4 (fun n -> Array.init 3 (corner (n land 1) (n lsr 1))) in
          let stray = ref 0. in
          for y' = 0 to (b - 1) / 2 do
            let y = 2 * y' in
            for x' = 0 to (b - 1) / 2 do
              let x = 2 * x' in
              let fx = float x /. float (b - 1) and fy = float y /. float (b - 1) in
              for k = 0 to 2 do
                let blend =
                  (c.(0).(k) *. (1. -. fx) *. (1. -. fy))
                  +. (c.(1).(k) *. fx *. (1. -. fy))
                  +. (c.(2).(k) *. (1. -. fx) *. fy)
                  +. (c.(3).(k) *. fx *. fy)
                in
                stray := !stray +. Float.abs (float (get t (x0 + x) (y0 + y) k) -. blend)
              done
            done
          done;
          let stray = !stray /. float (b / 2 * (b / 2) * 3) in
          let spread =
            let d a b =
              Float.abs (a.(0) -. b.(0)) +. Float.abs (a.(1) -. b.(1)) +. Float.abs (a.(2) -. b.(2))
            in
            Float.max (d c.(0) c.(3)) (d c.(1) c.(2))
          in
          if stray < 2.5 then
            if spread < 3. then incr flat
            else if spread >= 6. then begin
              incr ramps;
              let r = mean x0 y0 b b 0 and g = mean x0 y0 b b 1 and bl = mean x0 y0 b b 2 in
              let _, s, v = hsv (int_of_float r) (int_of_float g) (int_of_float bl) in
              if
                s > 0.3 && v > 0.25
                && Float.abs (light (int_of_float r) (int_of_float g) (int_of_float bl) -. ground)
                   > 0.08
              then incr blobs
            end
        end
      done
    done;
    let empty = ref 0 in
    for y = 0 to t.height - 1 do
      let r0 = get t 0 y 0 and g0 = get t 0 y 1 and b0 = get t 0 y 2 in
      let same = ref true and x = ref 1 in
      while !same && !x < t.width do
        if
          skipped t !x y
          || abs (get t !x y 0 - r0) + abs (get t !x y 1 - g0) + abs (get t !x y 2 - b0) > 12
        then same := false;
        incr x
      done;
      if !same then incr empty
    done;
    let blocks = float (max 1 !counted) in
    {
      flat = float !flat /. blocks;
      ramps = float !ramps /. blocks;
      blobs = float !blobs /. blocks;
      empty_rows = float !empty /. float t.height;
    }
  end

let%test
    "surface: corners kept in one array change no number [budget 300ms: 200 random pages with \
     ramps, blobs and media]" =
  let rng = Random.State.make [| 11 |] in
  List.for_all
    (fun _ ->
      let w = 8 + Random.State.int rng 60 and h = 8 + Random.State.int rng 60 in
      let b = Bytes.create (w * h * 3) in
      let base = Array.init 3 (fun _ -> Random.State.int rng 256)
      and slope = Array.init 3 (fun _ -> Random.State.int rng 7 - 3) in
      for y = 0 to h - 1 do
        for x = 0 to w - 1 do
          for k = 0 to 2 do
            let v =
              if Random.State.int rng 30 = 0 then Random.State.int rng 256
              else base.(k) + (slope.(k) * (x + y))
            in
            Bytes.set b ((((y * w) + x) * 3) + k) (Char.chr (max 0 (min 255 v)))
          done
        done
      done;
      let skip =
        if Random.State.bool rng then [ (Random.State.int rng w, Random.State.int rng h, 9, 9) ]
        else []
      in
      let px = v ~skip ~width:w ~height:h (Bytes.to_string b) in
      let ground = Random.State.float rng 1. in
      surface px ~ground = surface_reference px ~ground)
    (List.init 200 Fun.id)
