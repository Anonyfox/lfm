(** What an image planned in a concept's Imagery table is (rewrite/defaults.md 3): its [Kind]
    column. A generated image may stand only where the plan says [generated]. *)

type t =
  | Photo  (** Photographed: people, the product, places as they are. *)
  | Generated  (** Made with an image model. *)
  | Illustration  (** Drawn, by hand or in code. *)
  | Render  (** A 3D or product render. *)
  | Screenshot  (** A capture of a screen: the product's interface. *)

val all : t list

val of_string : string -> t option
(** Case-insensitive, surrounding spaces ignored. *)

val to_string : t -> string
(** As the table writes it: [photo], [generated], [illustration], [render], [screenshot]. *)
