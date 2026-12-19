(** robots.txt as Lighthouse's robots-txt audit validates it (core/audits/seo/robots-txt.js): each
    line a known directive, user-agent named, allow and disallow patterns that start with / or * and
    end any $, sitemaps absolute http, https or ftp URLs, and no rule before a user-agent. *)

val errors : string -> (int * string * string) list
(** Each invalid line: its number from 1, the line, and Lighthouse's message. *)
