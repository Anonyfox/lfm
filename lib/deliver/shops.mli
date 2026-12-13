(** Packages for digital shops (design 6.6): Etsy, Gumroad, Payhip and Ko-fi. One folder holds every
    file and listing image once; each shop's guide in [stores/] names the files and images it takes
    and every field ready to paste; the README says what the files hold and what to decide once.
    Never deployed. *)

type package = {
  name : string;
  source : string;  (** The folder it is built from, as the guides name it. *)
  listing : Shop_listing.t option;
  files : (string * string) list;  (** Each download (name, bytes), in order. *)
  groups : (string * string list) list;
      (** When Etsy's five files do not hold [files]: each ZIP's name and the files in it. *)
  images : (string * string) list;  (** Listing images (name, JPEG), in order. *)
  facts : string list;  (** What the files hold, as the build proved it. *)
  external_links : string list;  (** Addresses outside the product inside the files. *)
  notes : (string * string list) list;
      (** What a kind of product adds to a shop's guide before publishing, by the shop's key
          ([etsy], [gumroad], [payhip], [ko-fi]). *)
  decide : string list;  (** What the owner decides once for this kind of product, in the README. *)
}

val pack : file:string -> package -> (string * string) list * Lfm_base.Diagnostic.t list
(** The package's files (path inside it, bytes) and what a shop would refuse ([deliver.shops], at
    [file]): a file or Etsy's ZIPs over its limits, too many files, outside links, a listing image
    over {!image_bytes}. *)

val etsy_files : int

val etsy_file_bytes : int
(** 20 MB. *)

val everywhere : string list -> (string * string list) list
(** Notes for every shop's guide, as {!package.notes} takes them. *)

val image_bytes : int
(** 1 MB: the largest listing image every shop takes. *)

val max_images : string -> int
(** How many listing images a shop shows, by its key: Etsy 20, Gumroad 8, Payhip 4, Ko-fi 20. *)
