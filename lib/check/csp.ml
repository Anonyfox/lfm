open Lfm_base

type policy = { directives : (string * string list) list; report_only : bool; from : int }

(* What a meta tag's policy may not say (CSP3 section 3.3). *)
let meta_ignored = [ "frame-ancestors"; "report-uri"; "report-to"; "sandbox" ]

let parse ?(report_only = false) ?(from = -1) value =
  List.filter_map
    (fun one ->
      let directives =
        List.fold_left
          (fun acc d ->
            match List.filter (( <> ) "") (String.split_on_char ' ' (String.trim d)) with
            | name :: sources ->
                let name = String.lowercase_ascii name in
                if List.mem_assoc name acc || (from >= 0 && List.mem name meta_ignored) then acc
                else (name, sources) :: acc
            | [] -> acc)
          []
          (String.split_on_char ';'
             (String.map (function '\t' | '\n' | '\r' | '\012' -> ' ' | c -> c) one))
      in
      if directives = [] then None else Some { directives = List.rev directives; report_only; from })
    (String.split_on_char ',' value)

type request =
  | Url of { directive : string; url : Href.t; nonce : string; integrity : string }
  | Element of { directive : string; nonce : string; text : string }
  | Attribute of { directive : string; text : string }

(* The directives a check falls back through (CSP3 section 6.8.3). *)
let fallbacks = function
  | ("script-src-elem" | "script-src-attr") as d -> [ d; "script-src"; "default-src" ]
  | ("style-src-elem" | "style-src-attr") as d -> [ d; "style-src"; "default-src" ]
  | "frame-src" -> [ "frame-src"; "child-src"; "default-src" ]
  | ("base-uri" | "form-action") as d -> [ d ]
  | d -> [ d; "default-src" ]

let lower = String.lowercase_ascii
let keyword s k = lower s = k

let quoted_prefix p s =
  String.length s > String.length p + 1 && String.starts_with ~prefix:p (lower s)

let nonce_of s =
  if quoted_prefix "'nonce-" s && String.ends_with ~suffix:"'" s then
    Some (String.sub s 7 (String.length s - 8))
  else None

let hash_of s =
  List.find_map
    (fun alg ->
      let p = "'" ^ alg ^ "-" in
      if quoted_prefix p s && String.ends_with ~suffix:"'" s then
        Some (alg, String.sub s (String.length p) (String.length s - String.length p - 1))
      else None)
    [ "sha256"; "sha384"; "sha512" ]

(* Base64 as CSP compares it: URL-safe letters read as standard ones, padding ignored. *)
let norm b =
  String.concat ""
    (String.split_on_char '='
       (String.map (function '-' -> '+' | '_' -> '/' | c -> c) (String.trim b)))

let digest alg text =
  let raw =
    match alg with
    | "sha256" -> Digestif.SHA256.(to_raw_string (digest_string text))
    | "sha384" -> Digestif.SHA384.(to_raw_string (digest_string text))
    | _ -> Digestif.SHA512.(to_raw_string (digest_string text))
  in
  norm (Base64.encode raw)

let hash_matches sources text =
  List.exists
    (fun s -> match hash_of s with Some (alg, b) -> digest alg text = norm b | None -> false)
    sources

(* An integrity attribute's hashes ("sha384-..." separated by spaces). *)
let integrity_matches sources integrity =
  List.exists
    (fun i ->
      match String.index_opt i '-' with
      | Some k ->
          let alg = lower (String.sub i 0 k)
          and b = String.sub i (k + 1) (String.length i - k - 1) in
          let b = match String.index_opt b '?' with Some q -> String.sub b 0 q | None -> b in
          List.exists
            (fun s ->
              match hash_of s with Some (a, h) -> a = alg && norm h = norm b | None -> false)
            sources
      | None -> false)
    (List.filter (( <> ) "") (String.split_on_char ' ' integrity))

let default_port = function
  | "http" | "ws" -> Some 80
  | "https" | "wss" -> Some 443
  | "ftp" -> Some 21
  | _ -> None

let port_of (u : Href.t) = match u.port with Some p -> Some p | None -> default_port u.scheme

(* A scheme a source allows, CSP3 6.7.2.8: the same, or the secure upgrade of it. *)
let scheme_part_matches a b =
  a = b
  || (a = "http" && b = "https")
  || (a = "ws" && (b = "wss" || b = "http" || b = "https"))
  || (a = "wss" && b = "https")

let host_of (u : Href.t) =
  match u.host with
  | Some (Domain d) -> Some (lower d)
  | Some (Ipv4 a) -> Some a
  | Some (Ipv6 a) -> Some ("[" ^ a ^ "]")
  | _ -> None

(* A host-source: [scheme://]host[:port][/path]. *)
let host_source_matches ~(self : Href.t) src (u : Href.t) =
  let scheme, rest =
    match Text.find src "://" with
    | Some k ->
        (Some (lower (String.sub src 0 k)), String.sub src (k + 3) (String.length src - k - 3))
    | None -> (None, src)
  in
  let hostport, path =
    match String.index_opt rest '/' with
    | Some k -> (String.sub rest 0 k, Some (String.sub rest k (String.length rest - k)))
    | None -> (rest, None)
  in
  let host, port =
    (* An IPv6 literal keeps its colons inside brackets. *)
    match String.rindex_opt hostport ':' with
    | Some k when not (String.contains (String.sub hostport k (String.length hostport - k)) ']') ->
        ( lower (String.sub hostport 0 k),
          Some (String.sub hostport (k + 1) (String.length hostport - k - 1)) )
    | _ -> (lower hostport, None)
  in
  let scheme_ok =
    match scheme with
    | Some s -> scheme_part_matches s u.scheme
    | None -> scheme_part_matches self.scheme u.scheme
  in
  let host_ok =
    match host_of u with
    | None -> false
    | Some h ->
        if host = "*" then true
        else if String.starts_with ~prefix:"*." host then
          let suffix = String.sub host 1 (String.length host - 1) in
          String.ends_with ~suffix h && String.length h > String.length suffix
        else h = host
  in
  let port_ok =
    match port with
    | Some "*" -> true
    | Some p -> (
        match (int_of_string_opt p, port_of u) with
        | Some n, Some m -> n = m || (n = 80 && m = 443 && u.scheme = "https")
        | _ -> false)
    | None -> (
        let want = default_port (match scheme with Some s -> s | None -> u.scheme) in
        match (want, port_of u) with
        | Some w, Some m -> w = m || (w = 80 && m = 443 && u.scheme = "https")
        | None, None -> true
        | _ -> false)
  in
  let path_ok =
    match path with
    | None | Some "" -> true
    | Some p ->
        let p = Href.percent_decode p and up = Href.percent_decode u.path in
        if String.ends_with ~suffix:"/" p then String.starts_with ~prefix:p up else p = up
  in
  scheme_ok && host_ok && port_ok && path_ok

let self_matches ~(self : Href.t) (u : Href.t) =
  host_of self = host_of u
  && ((self.scheme = u.scheme && port_of self = port_of u)
     || (self.scheme = "http" && u.scheme = "https" && port_of u = Some 443))

let url_matches ~self sources (u : Href.t) =
  List.exists
    (fun s ->
      let l = lower s in
      if l = "*" then
        List.mem u.scheme [ "http"; "https"; "ws"; "wss" ] || u.scheme = self.Href.scheme
      else if l = "'self'" then self_matches ~self u
      else if String.length l > 0 && l.[0] = '\'' then false
      else if String.ends_with ~suffix:":" l && not (String.contains l '/') then
        scheme_part_matches (String.sub l 0 (String.length l - 1)) u.scheme
      else host_source_matches ~self s u)
    sources

let allows ~self p req =
  let directive =
    match req with Url r -> r.directive | Element r -> r.directive | Attribute r -> r.directive
  in
  match List.find_map (fun d -> List.assoc_opt d p.directives) (fallbacks directive) with
  | None -> true
  | Some sources ->
      let has k = List.exists (fun s -> keyword s k) sources in
      let script = String.starts_with ~prefix:"script-src" directive in
      let nonces = List.filter_map nonce_of sources in
      let hashed = List.exists (fun s -> hash_of s <> None) sources in
      let strict = script && has "'strict-dynamic'" in
      (* Nonces, hashes and 'strict-dynamic' switch 'unsafe-inline' off (CSP3 6.7.3.2). *)
      let unsafe_inline = has "'unsafe-inline'" && nonces = [] && (not hashed) && not strict in
      let nonce_ok n = n <> "" && List.mem n nonces in
      begin match req with
      | Element r -> nonce_ok r.nonce || hash_matches sources r.text || unsafe_inline
      | Attribute r -> unsafe_inline || (has "'unsafe-hashes'" && hash_matches sources r.text)
      | Url r ->
          nonce_ok r.nonce
          || (script && r.integrity <> "" && integrity_matches sources r.integrity)
          || ((not strict) && url_matches ~self sources r.url)
      end

let upgrades policies =
  List.exists
    (fun p -> (not p.report_only) && List.mem_assoc "upgrade-insecure-requests" p.directives)
    policies

(* ── Tests ── *)

let%fixture u s = Result.get_ok (Href.parse s)

let%fixture ok p r =
  List.for_all (fun pol -> allows ~self:(u "https://shop.dev/p/") pol r) (parse p)

let%fixture url ?(nonce = "") ?(integrity = "") d s =
  Url { directive = d; url = u s; nonce; integrity }

let%test "fallbacks, 'self', hosts with wildcards, ports and paths, schemes" =
  let p = "default-src 'self'; img-src * data:; script-src https://cdn.dev/js/ *.cdn.dev:8443" in
  ok p (url "img-src" "https://anywhere.example/a.png")
  && ok p (url "img-src" "data:image/png;base64,AA")
  && ok p (url "font-src" "https://shop.dev/f.woff2")
  && (not (ok p (url "font-src" "https://fonts.example/f.woff2")))
  && ok p (url "script-src-elem" "https://cdn.dev/js/a.js")
  && (not (ok p (url "script-src-elem" "https://cdn.dev/other.js")))
  && ok p (url "script-src-elem" "https://x.cdn.dev:8443/a.js")
  && (not (ok p (url "script-src-elem" "https://cdn.dev:8443/a.js")))
  && (not (ok p (url "script-src-elem" "http://cdn.dev/js/a.js")))
  (* A directive missing, with no fallback the policy has, allows all. *)
  && ok "img-src 'none'" (url "script-src-elem" "https://x.example/a.js")
  && not (ok "img-src 'none'" (url "img-src" "https://shop.dev/a.png"))

let%test "inline code: unsafe-inline, nonces, hashes, and what switches unsafe-inline off" =
  let text = "alert(1)" in
  let h = "'sha256-" ^ Base64.encode Digestif.SHA256.(to_raw_string (digest_string text)) ^ "'" in
  let el ?(nonce = "") () = Element { directive = "script-src-elem"; nonce; text } in
  ok "script-src 'unsafe-inline'" (el ())
  && (not (ok "script-src 'self'" (el ())))
  && (not (ok "script-src 'unsafe-inline' 'nonce-abc'" (el ())))
  && ok "script-src 'unsafe-inline' 'nonce-abc'" (el ~nonce:"abc" ())
  && ok ("script-src " ^ h) (el ())
  && (not (ok "style-src 'self'" (Attribute { directive = "style-src-attr"; text = "color:red" })))
  && ok "style-src 'self' 'unsafe-inline'" (Attribute { directive = "style-src-attr"; text = "x" })
  && (not (ok ("script-src " ^ h) (Attribute { directive = "script-src-attr"; text })))
  && ok ("script-src 'unsafe-hashes' " ^ h) (Attribute { directive = "script-src-attr"; text })

let%test "strict-dynamic: a parser-inserted script needs a nonce or a hash" =
  let p = "script-src 'strict-dynamic' 'nonce-r4nd' https: 'unsafe-inline'" in
  (not (ok p (url "script-src-elem" "https://cdn.dev/a.js")))
  && ok p (url ~nonce:"r4nd" "script-src-elem" "https://cdn.dev/a.js")
  && ok "script-src 'sha384-AbC='"
       (url ~integrity:"sha384-AbC" "script-src-elem" "https://x.example/a.js")

let%test "parsing: several policies, meta's ignored directives, upgrade-insecure-requests" =
  match parse ~from:3 "default-src 'self'; frame-ancestors 'none'; upgrade-insecure-requests" with
  | [ p ] ->
      p.from = 3
      && (not (List.mem_assoc "frame-ancestors" p.directives))
      && upgrades [ p ]
      && List.length (parse "img-src 'self', script-src 'none'") = 2
      && not (upgrades (parse ~report_only:true "upgrade-insecure-requests"))
  | _ -> false
