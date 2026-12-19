(** The rules a compile reports. *)

val page_missing : Lfm_base.Rule.t
val component_missing : Lfm_base.Rule.t
val component_name : Lfm_base.Rule.t
val site_empty : Lfm_base.Rule.t
val init : Lfm_base.Rule.t
val html_syntax : Lfm_base.Rule.t
val compaction : Lfm_base.Rule.t
val stale : Lfm_base.Rule.t
val check_read : Lfm_base.Rule.t
val engine : Lfm_base.Rule.t
val leftover : Lfm_base.Rule.t
val failed : Lfm_base.Rule.t
val css : Lfm_base.Rule.t
val css_dropped : Lfm_base.Rule.t
val js : Lfm_base.Rule.t
val js_warning : Lfm_base.Rule.t
val inject : Lfm_base.Rule.t
val missing : Lfm_base.Rule.t
val unformatted : Lfm_base.Rule.t
val hint : Lfm_base.Rule.t
val critical : Lfm_base.Rule.t
val outside : Lfm_base.Rule.t
val image : Lfm_base.Rule.t
val sizes : Lfm_base.Rule.t
val icon_small : Lfm_base.Rule.t
val images_cmyk : Lfm_base.Rule.t
val social_fonts : Lfm_base.Rule.t
val public_collision : Lfm_base.Rule.t
val public_outside : Lfm_base.Rule.t
val links_declared : Lfm_base.Rule.t
val links_form : Lfm_base.Rule.t
val links_fragments : Lfm_base.Rule.t
val links_orphan : Lfm_base.Rule.t
val links_relative : Lfm_base.Rule.t
val links_syntax : Lfm_base.Rule.t
val links_unknown : Lfm_base.Rule.t
val updated : Lfm_base.Rule.t

val metrics_failed : string -> Lfm_native.Style.doc -> Lfm_base.Diagnostic.t list
(** A [build.engine] error for the file when Lantern could not simulate its Lighthouse metrics. *)
