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
