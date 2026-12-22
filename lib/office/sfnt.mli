(** TrueType and OpenType faces read by their bytes: what a face is (family, weight, slot,
    embedding, variable), its metrics (units per em, win and typographic lines, mean advance) and
    which characters it draws. Bounded: every offset and length is checked against the file, and
    nothing is allocated from a size the file declares before the bytes behind it are seen. *)

type slot = Regular | Bold | Italic | Bold_italic

val slot_name : slot -> string
(** [Regular], [Bold], [Italic], [BoldItalic]: the names Word's embedding elements carry. *)

val slot_of : weight:int -> italic:bool -> slot
(** Bold from weight 600. *)

type cmap
(** The characters a face draws, as sorted runs of code points to consecutive glyphs. *)

type face = {
  family : string;  (** Name ID 16, else 1; Windows Unicode preferred, Mac Roman the fallback. *)
  weight : int;  (** OS/2 usWeightClass. *)
  italic : bool;  (** fsSelection bit 0. *)
  slot : slot;
  embeddable : bool;
      (** fsType has neither restricted-licence (0x0002) nor bitmap-only (0x0200). *)
  variable : bool;  (** Has an [fvar] table: Word and Pages need static faces. *)
  units_per_em : int;
  win_ascent : int;
  win_descent : int;
  natural : float;  (** Word's single line in em: (winAscent + winDescent) / unitsPerEm. *)
  typo : float;  (** The typographic line in em: ascender - descender + line gap. *)
  serif : bool;  (** OS/2 family class 1–7, or class 0 with a PANOSE serif style 2–10. *)
  avg_char : float;  (** Mean advance in em over running English and German text. *)
  tabular_digits : bool;  (** 0–9 share one advance. *)
  cmap : cmap;
  num_glyphs : int;
  advances : int array;  (** hmtx advance widths in font units, by glyph. *)
  tabular : (int * int) list;
      (** The ASCII characters the font's [tnum] feature draws with another glyph, and that glyph.
      *)
}

val read : string -> (face, string) result
(** A face from a font file's bytes, or why it is not one. Collections, WOFF and WOFF2 are not
    faces. *)

val table_bytes : string -> string -> (string, string) result
(** [table_bytes file tag]: a table's bytes from a font file's bytes, or why there are none. *)

val name_string : string -> int -> string
(** [name_string file id]: a name record of a font file ({!face}'s preference: Windows Unicode, US
    English first, Mac Roman the fallback), trimmed; [""] when it has none. *)

val glyph : face -> Uchar.t -> int
(** The glyph a character maps to; [0] (.notdef) when the face lacks it. Binary search. *)

val covers : face -> Uchar.t -> bool

val advance : ?tabular:bool -> face -> Uchar.t -> float
(** The character's advance in em, an "M"'s where the face lacks it (as Go's width). [tabular]
    (default false): as set with tabular figures. *)

val font_key : string -> string
(** The embedding key of a family: the first 16 bytes of SHA-256 of ["lfm-font:" ^ name] as an
    uppercase GUID in braces. *)

val obfuscate : key:string -> string -> string
(** ECMA-376 Part 1 §17.8.1 as Word reads it: the first 32 bytes XORed with the key's 16 bytes in
    reverse order. An involution. A key that does not give 16 bytes leaves the data unchanged. *)
