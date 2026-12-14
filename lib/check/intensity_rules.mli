(** Intensity (section 14): each content section of a page lfm builds against the contract of the
    page's level ([intensity.section], [intensity.page], [intensity.first-screen],
    [intensity.ceiling]), measured by {!Shape}; and what holds at every level: movement a visitor
    can pause ([ux.pause]), loops that say what they show ([ux.captions]). *)

val rules : Lfm_base.Rule.t list
val checks : Check.t list
