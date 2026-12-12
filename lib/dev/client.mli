(** The browser side of lfm dev (section 9), injected into served pages only: reloads a page its
    compile changed (scroll kept), swaps stylesheets in place when only those changed, and shows the
    page's errors over its last good version, with a small count of its warnings in a corner. *)

val script : string
(** The [<script data-lfm-dev>] element, listening on /_dev/events. *)
