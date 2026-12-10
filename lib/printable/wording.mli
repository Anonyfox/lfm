(** The few texts lfm writes for a printable (its download page, listing images, store facts), in
    English, German, French and Spanish; English for any other language. Placeholders: [%s] the
    name, [%d] a count. *)

type t = {
  heading : string;  (** [Download: %s] *)
  thanks : string;
  keep : string;
  print_note : string;
  digital_note : string;
  page : string;
  pages : string;
  included : string;  (** [Everything included: %d pages] *)
  sizes_line : string;  (** [%d pages in every file] *)
  pages_per_file : string;  (** [%d pages per file, in %s] *)
  links_checked : string;  (** [%d internal links, every one checked] *)
  to_cut : string;  (** [%d pages to cut out] *)
}

val for_lang : string -> t

val count : t -> int -> string
(** [1 page], [3 pages]. *)

val fill : string -> string -> string
(** [fill template value]: the template with its one [%s] or [%d] replaced. *)
