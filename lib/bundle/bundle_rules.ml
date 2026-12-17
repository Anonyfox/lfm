open Lfm_base

let config =
  Rule.define "bundle.config" "A bundle holds two or more deliverables and says how it sells."
    ~help:
      "Errors when deliverables.bundle has no name, holds fewer than two deliverables (its units, \
       or every deliverable of the page when it names none), names a unit the page or the site \
       does not have, sells other than page, shops or free, prices a free bundle, or names an \
       offer that is not in offers; and when a deliverable's sell is bundle but no bundle holds \
       it. A unit is a kind of this page (\"deck\") or of another page \
       (\"/guides/sourdough/book\"). A misconfigured bundle sells nothing."

let () =
  Rule.rename "bundle.listing" Lfm_deliver.Deliver_rules.listing;
  Rule.rename "bundle.channels" Lfm_deliver.Deliver_rules.shops
