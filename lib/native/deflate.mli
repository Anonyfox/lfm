(** Raw DEFLATE (RFC 1951) through flate2 over zlib-rs (native/rust/src/deflate.rs), for the ZIP
    archives lfm writes: .xlsx, EPUB and the shops' packages. One call compresses every entry of an
    archive, on several threads when there is enough to compress. The same inputs at the same level
    are the same bytes on every platform. *)

val level : int
(** The level lfm's archives use (rewrite/spreadsheet.md 5.1 has the measurements behind it). *)

val compress : ?level:int -> string list -> ((string * int32) list, string) result
(** [compress inputs]: each input deflated ([level] 1 to 9, default {!level}), with its CRC-32, in
    order. *)

val compressor : Lfm_base.Zip.compressor
(** {!compress} at {!level}, for {!Lfm_base.Zip}. *)

val store : (string * string) list -> string
(** {!Lfm_base.Zip.store}, compressed. *)

val ordered : (string * string) list -> string
(** {!Lfm_base.Zip.ordered}, compressed. *)
