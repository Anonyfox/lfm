(** The ZIP a buyer downloads: its entries sorted, each name once, dated 2026-01-01 so the bytes
    depend only on the files. Text entries (licences, notes) are deflated when that makes them
    smaller; documents, PDFs, fonts and images go in as they are, so a buyer's unzip is instant and
    the bytes never depend on a compressor's level. *)

val zip : (string * string) list -> (string, string) result
(** The archive, or [Error name] for a name two entries share. *)
