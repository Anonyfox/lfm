(** ZIP archives, reproducible: names sorted (or in the order given), one fixed time. What .xlsx,
    EPUB and the shops' packages are made of.

    Entries are DEFLATE-compressed when a {!compressor} is given (lfm_base cannot call the native
    engines; [Lfm_native.Deflate] passes one), each kept stored when compressing would not make it
    smaller. Always stored: an entry named [mimetype] (OCF and ODF require it uncompressed, and
    first), and files compressed already (JPEG, PNG, WebP, GIF, WOFF, archives), which deflate
    cannot shrink. *)

type compressor = string list -> (string * int32) list option
(** Raw DEFLATE (RFC 1951) of each input, in order, with the CRC-32 of the input; [None] when the
    compressor failed, and every entry is then stored. Deterministic: the same inputs give the same
    bytes. *)

val store : ?deflate:compressor -> (string * string) list -> string
(** [store files]: each (name, bytes) once, by name. *)

val ordered : ?deflate:compressor -> (string * string) list -> string
(** [ordered files]: in the order given (EPUB needs its mimetype first), each name once. *)

val crc32 : string -> int32
(** The CRC-32 zip uses. *)

val entries : string -> (string * int * int * int) list option
(** Each entry of an archive lfm wrote, in order: name, method (0 stored, 8 deflated), compressed
    and uncompressed size; [None] when the bytes are no such archive. For tests and measurements. *)

(** {1 Office packages}

    Word refuses entries without a version or a date, and LibreOffice stored entries followed by a
    data descriptor: these entries carry version 2.0, one fixed date, their sizes in the local
    header and no extra field, and flag UTF-8 only on a name that needs it. *)

type entry =
  | File of string * string  (** name, bytes: compressed when that makes them smaller *)
  | Deflated of { name : string; data : string; crc : int32; size : int }
      (** compressed before, once for many archives (a font every document embeds): raw DEFLATE, the
          CRC-32 and size of the original *)

val pack : ?deflate:compressor -> date:int * int * int -> entry list -> string
(** [pack ~date:(year, month, day) entries]: in the order given, each name once, every entry dated
    [date] at midnight. *)

(** {1 Reading} *)

val inflate : ?limit:int -> string -> (string, string) result
(** Raw DEFLATE (RFC 1951) decoded, or why it cannot be; with [limit], decoding stops once that many
    bytes are out (at least that many, when the data holds them). *)

type header = {
  name : string;
  meth : int;  (** 0 stored, 8 deflated *)
  flags : int;  (** of the local header *)
  made : int;  (** version made by, its low byte: 20 is 2.0 *)
  needed : int;  (** version needed to extract, of the local header *)
  time : int;
  date : int;  (** MS-DOS date of the local header; 0 is none *)
  crc : int32;
  data : string;  (** as stored *)
  size : int;  (** uncompressed *)
  extra : int;  (** extra field bytes, local and central *)
}

val read : string -> (header list, string) result
(** Every entry of an archive through its central directory and local headers, in directory order.
*)

val contents : header -> (string, string) result
(** An entry's bytes, its size and CRC-32 checked. *)
