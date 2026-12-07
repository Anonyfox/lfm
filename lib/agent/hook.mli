(** The hook a harness runs after a tool and at the end of a turn (section 8): the verdict of the
    touched site's sources (stored, or compiled in-process), told as only what changed since this
    session last looked; at the end of a turn, a block when a touched site has errors, once per
    verdict. *)

val project_of : string -> Lfm_site.Discover.project option
(** The site or standalone page a folder belongs to: the nearest [lfm-root.json] above it, else the
    nearest page [lfm.json]. *)

val run :
  ?par:Lfm_par.t -> ?wait:float -> harness:Harness.t -> stop:bool -> input:string -> unit -> string
(** The answer for the harness's stdout, given its payload; [""] for nothing. Never raises. [wait]
    is how long it waits for another compile of the site, by default well inside {!Harness.timeout};
    past it the answer says the change was not checked, and the next tool's answer includes it. *)
