(** The fetcher with the system's root certificates (section 7): {!Lfm_native.Http.get}, trusting
    the file [SSL_CERT_FILE] names, else on macOS the system's keychains (as
    [security find-certificate] exports them, roots an administrator added included), else the
    distribution's bundle. The roots are read once a process, the first time a URL is fetched. *)

val get : ?per_file:int -> ?timeout:float -> string list -> Lfm_native.Http.response list
