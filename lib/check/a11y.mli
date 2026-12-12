(** What assistive technology makes of a page, as far as markup decides it: roles, accessible names,
    labels, and which elements take keyboard focus. A focused static computation of the accessible
    name, not the whole algorithm. *)

val role_spec : string -> Lighthouse_data.role option
(** A role as axe-core defines it (Lighthouse_data): the one table of roles every check reads. *)

val attr_spec : string -> Lighthouse_data.attr option
(** An ARIA attribute as axe-core defines it. *)

val aria_role : string -> bool
(** A role axe-core knows that is not abstract. *)

val axe_explicit_role : Dom.t -> int -> string option
(** The explicit role as axe reads [role]: the first lowercased, space-separated token that
    {!aria_role} knows. *)

val axe_implicit_role : Dom.t -> int -> string
(** The role HTML gives the element as axe maps it (HTML-AAM): [generic] for generic elements, a
    form or section named by attribute only. *)

val role : Dom.t -> int -> string
(** The first known ARIA role in [role], or [""]. *)

val implicit_role : Ctx.t -> int -> string
(** The role browsers give the element without a [role] attribute (HTML-AAM): [link] for [<a href>],
    [banner] for a [<header>] outside sectioning, [region] for a named [<section>]; [""] for a
    generic element. *)

val exposed_role : Ctx.t -> int -> string
(** Its [role], else its implicit role: what assistive technology announces. *)

val needs_name : string -> bool
(** Roles that must have an accessible name. *)

val standalone : string -> bool
(** Roles a keyboard user operates on their own (button, checkbox, textbox…). *)

val labelable : Dom.t -> int -> bool
val native_keyboard : Dom.t -> int -> bool

val unexposed : Dom.t -> int -> bool
(** Hidden from everyone ([hidden]) or from assistive technology ([aria-hidden]), here or above. *)

val target : Ctx.t -> string -> int option

val label_target : Ctx.t -> int -> int
(** A label's control: its [for] target, else the first labelable element inside it; [-1]. *)

val labels : (int, int list) Hashtbl.t Ctx.Fact.t
(** The labels of each labelable element, in document order. *)

val managed : (string, int list) Hashtbl.t Ctx.Fact.t
(** For each id, the elements whose [aria-activedescendant] names it. *)

val visible_text : Dom.t -> int -> string
(** The text inside, as names are made of it: hidden content, scripts and fields aside; images count
    by their alt. *)

val accessible_name : Ctx.t -> int -> string

val control_name : Ctx.t -> int -> string
(** The accessible name, else its labels' names. *)

val tabindex : Dom.t -> int -> int option
(** A valid [tabindex]. *)

val disabled : Dom.t -> int -> bool

val tabbable : Dom.t -> int -> bool
(** In the Tab order as the page loads. *)
