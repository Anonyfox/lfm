(* Ported from Go lfm's internal/fontcheck Inspect: the same bounds, the same messages. *)
type kind = Woff2 | Woff | Truetype | Opentype | Collection

let kind b =
  if String.length b < 4 then None
  else
    match String.sub b 0 4 with
    | "wOF2" -> Some Woff2
    | "wOFF" -> Some Woff
    | "\x00\x01\x00\x00" | "true" -> Some Truetype
    | "OTTO" -> Some Opentype
    | "ttcf" -> Some Collection
    | _ -> None

let name = function
  | Woff2 -> "woff2"
  | Woff -> "woff"
  | Truetype -> "truetype"
  | Opentype -> "opentype"
  | Collection -> "collection"

type info = { kind : kind option; sfnt_bytes : int; issue : string option; unread : string option }

let u16 b k = (Char.code b.[k] lsl 8) lor Char.code b.[k + 1]
let u32 b k = (u16 b k lsl 16) lor u16 b (k + 2)
let fits b off size = off + size <= String.length b

(* A WOFF2 UIntBase128: at most five bytes, no leading zeros, no overflow. *)
let base128 b pos =
  let rec go j v =
    if j = 5 || !pos >= String.length b then false
    else
      let c = Char.code b.[!pos] in
      incr pos;
      if (j = 0 && c = 0x80) || v land 0xfe000000 <> 0 then false
      else
        let v = (v lsl 7) lor (c land 0x7f) in
        if c land 0x80 = 0 then true else go (j + 1) v
  in
  go 0 0

let woff2_tags =
  [| "cmap"; "head"; "hhea"; "hmtx"; "maxp"; "name"; "OS/2"; "post"; "cvt "; "fpgm"; "glyf";
     "loca"; "prep"; "CFF "; "VORG"; "EBDT"; "EBLC"; "gasp"; "hdmx"; "kern"; "LTSH"; "PCLT";
     "VDMX"; "vhea"; "vmtx"; "BASE"; "GDEF"; "GPOS"; "GSUB"; "EBSC"; "JSTF"; "MATH"; "CBDT";
     "CBLC"; "COLR"; "CPAL"; "SVG "; "sbix"; "acnt"; "avar"; "bdat"; "bloc"; "bsln"; "cvar";
     "fdsc"; "feat"; "fmtx"; "fvar"; "gvar"; "hsty"; "just"; "lcar"; "mort"; "morx"; "opbd";
     "prop"; "trak"; "Zapf"; "Silf"; "Glat"; "Gloc"; "Feat"; "Sill" |]
[@@ocamlformat "disable"]

exception Bad of string

let inspect b =
  let n = String.length b in
  let k = kind b in
  let base = { kind = k; sfnt_bytes = 0; issue = None; unread = None } in
  let sfnt = ref 0 in
  let bad s = raise (Bad s) in
  try
    match k with
    | None -> bad "an unrecognised font signature (not a font, or a legacy format browsers refuse)"
    | Some Collection ->
        if n < 12 then bad "a truncated font collection header";
        let count = u32 b 8 in
        if count = 0 || 12 + (4 * count) > n then bad "a collection directory past the file's end";
        { base with unread = Some "collection faces and glyphs are not decoded" }
    | Some (Truetype | Opentype) ->
        if n < 12 then bad "a truncated SFNT header";
        let tables = u16 b 4 in
        if tables = 0 || 12 + (16 * tables) > n then
          bad "an SFNT table directory past the file's end";
        if tables > 1024 then
          { base with unread = Some "a table directory beyond the inspection budget" }
        else begin
          for j = 0 to tables - 1 do
            let r = 12 + (16 * j) in
            if not (fits b (u32 b (r + 8)) (u32 b (r + 12))) then
              bad "an SFNT table past the file's end"
          done;
          base
        end
    | Some ((Woff | Woff2) as kind) ->
        let format = name kind in
        if n < if kind = Woff2 then 48 else 44 then bad ("a truncated " ^ format ^ " header");
        if u32 b 8 <> n then bad ("a " ^ format ^ " length that differs from the file's");
        let tables = u16 b 12 in
        if tables = 0 then bad "no table directory entries";
        if tables > 1024 then
          { base with unread = Some "a table directory beyond the inspection budget" }
        else begin
          sfnt := u32 b 16;
          let collection = String.sub b 4 4 = "ttcf" in
          let result = ref None in
          if kind = Woff then begin
            if u16 b 14 <> 0 then bad "a nonzero reserved WOFF header field";
            if 44 + (20 * tables) > n then bad "a WOFF table directory past the file's end";
            let total = ref (12 + (16 * tables)) in
            for j = 0 to tables - 1 do
              let r = 44 + (20 * j) in
              let off = u32 b (r + 4)
              and compressed = u32 b (r + 8)
              and original = u32 b (r + 12) in
              if off < 44 + (20 * tables) || compressed > original || not (fits b off compressed)
              then bad "a WOFF table outside the file";
              total := !total + ((original + 3) land lnot 3)
            done;
            if !total <> !sfnt then bad "a declared WOFF size that disagrees with its tables"
          end
          else begin
            let compressed = u32 b 20 in
            if compressed = 0 || compressed > n - 48 then
              bad "a WOFF2 compressed block past the file's end";
            if collection then
              result :=
                Some
                  {
                    base with
                    sfnt_bytes = !sfnt;
                    unread = Some "a WOFF2 collection's payload is not decoded";
                  }
            else begin
              let pos = ref 48 in
              for _ = 1 to tables do
                if !pos >= n then bad "a truncated WOFF2 directory";
                let flags = Char.code b.[!pos] in
                incr pos;
                let tag = flags land 63 and version = flags lsr 6 in
                let tname =
                  if tag = 63 then begin
                    if !pos + 4 > n then bad "a truncated WOFF2 custom tag";
                    let t = String.sub b !pos 4 in
                    pos := !pos + 4;
                    t
                  end
                  else woff2_tags.(tag)
                in
                if not (base128 b pos) then bad "an invalid WOFF2 table length";
                let transformed =
                  if tname = "glyf" || tname = "loca" then version <> 3 else version <> 0
                in
                if transformed && not (base128 b pos) then
                  bad "an invalid WOFF2 transformed table length"
              done;
              if !pos + compressed > n then bad "a WOFF2 directory and block past the file's end"
            end
          end;
          match !result with
          | Some r -> r
          | None ->
              let meta = if kind = Woff2 then 28 else 24 in
              List.iter
                (fun at ->
                  let off = u32 b at and size = u32 b (at + 4) in
                  if off = 0 <> (size = 0) || not (fits b off size) then
                    bad "a metadata or private block past the file's end")
                [ meta; meta + 12 ];
              { base with sfnt_bytes = !sfnt }
        end
  with Bad s -> { base with sfnt_bytes = !sfnt; issue = Some s }

(* ── Tests ── *)

let%fixture be16 v = String.init 2 (fun i -> Char.chr ((v lsr (8 * (1 - i))) land 0xff))
let%fixture be32 v = String.init 4 (fun i -> Char.chr ((v lsr (8 * (3 - i))) land 0xff))

let%test "signatures, and tables that stay inside the file" =
  let ttf =
    "\x00\x01\x00\x00" ^ be16 1 ^ String.make 6 '\000' ^ "cmap" ^ be32 0 ^ be32 28 ^ be32 4 ^ "abcd"
  in
  let broken =
    "\x00\x01\x00\x00" ^ be16 1 ^ String.make 6 '\000' ^ "cmap" ^ be32 0 ^ be32 28 ^ be32 400
  in
  kind "wOF2xxxx" = Some Woff2
  && (inspect ttf).issue = None
  && (inspect broken).issue = Some "an SFNT table past the file's end"
  && (inspect "GIF89a").issue <> None
  && (inspect "wOF2").issue = Some "a truncated woff2 header"
  && (inspect ("wOFF" ^ String.make 4 '\000' ^ be32 99 ^ String.make 40 '\000')).issue
     = Some "a woff length that differs from the file's"

let%prop "any bytes: an answer, never an exception [budget 200ms: 300 random files]" =
 fun (s : string) ->
  let heads = [ "wOF2"; "wOFF"; "\x00\x01\x00\x00"; "OTTO"; "ttcf" ] in
  List.for_all
    (fun h ->
      ignore (inspect (h ^ s));
      true)
    heads
