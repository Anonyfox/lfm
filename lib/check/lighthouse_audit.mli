(** What Lighthouse's audits share: the audit and its verdict, and the page as the audits read it,
    worked out once per page. *)

type category = Accessibility | Best_practices | Seo  (** Performance is scored from metrics. *)
type verdict = Na | Pass | Fail of (int option * string) list

type audit = {
  id : string;
  category : category;
  weight : float;
  title : string;  (** What passing means, as Lighthouse titles it. *)
  fix : string;
  judge : (Ctx.t -> verdict) option;
      (** [None] for what a build cannot see: the host's redirects and status codes, its robots.txt
          as served, the browser's deprecation reports and issues panel, cookies set by other sites.
          Lighthouse scores those passed for a page served as built, so they count into the score as
          passed and are no rule of lfm's. *)
}

val lower : string -> string
(** Trimmed and lowercased. *)

val attr : Dom.t -> int -> string -> string
(** The attribute's value, [""] without it. *)

val has : Dom.t -> int -> string -> bool

val elements : Ctx.t -> int list
(** The page's elements outside templates, in order. *)

val named : Ctx.t -> string -> int list
(** Those with this tag name. *)

val explicit : Dom.t -> int -> string option
(** {!A11y.axe_explicit_role}. *)

val role : Ctx.t -> int -> string
(** The explicit role, else the implicit one, as axe reads them. *)

val shown : Dom.t -> int -> bool
(** Exposed to assistive technology. *)

val aria_attrs : Ctx.t -> int -> (string * string) list
(** The element's [aria-*] attributes, names lowercased; read once per page. *)

val with_aria : Ctx.t -> int list
(** The elements outside templates with any [aria-*] attribute, in order. *)

val name : Ctx.t -> int -> string
val control_name : Ctx.t -> int -> string

val owned : Ctx.t -> Dom.t -> int -> int list
(** The elements a role owns: element descendants through those without a role of their own, plus
    [aria-owns]. *)

val fails : (int option * string) list -> verdict
(** [Pass] for none, else [Fail]. *)

val judge_each : 'a list -> ('a -> (int option * string) option) -> verdict
(** [Na] for no elements; else each judged. *)

val el : int -> string -> (int option * string) option
(** A failure at an element. *)

val valid_lang : string -> bool
(** A language tag whose primary subtag is well formed ([en], [de-DE], [x-…]). *)

val field : Dom.t -> int -> bool
(** A form field a person types or picks into: an input other than hidden and buttons, a select, a
    textarea. *)
