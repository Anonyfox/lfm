(* The WHATWG URL Standard's basic URL parser (https://url.spec.whatwg.org/), written as functions
   over the parts of the input instead of the standard's character-by-character state machine:
   scheme, then authority (credentials, host, port), path, query, fragment. *)

type host = Domain of string | Ipv4 of string | Ipv6 of string | Opaque of string | Empty

type t = {
  scheme : string;
  username : string;
  password : string;
  host : host option;
  port : int option;
  path : string;
  opaque : bool;
  query : string option;
  fragment : string option;
}

exception Fail of string

let fail m = raise (Fail m)

let default_port = function
  | "http" | "ws" -> Some 80
  | "https" | "wss" -> Some 443
  | "ftp" -> Some 21
  | _ -> None

let is_special = function "http" | "https" | "ws" | "wss" | "ftp" | "file" -> true | _ -> false
let%fixture special u = is_special u.scheme
let alpha c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
let digit c = c >= '0' && c <= '9'
let hex c = digit c || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')

let hex_value c =
  if digit c then Char.code c - 48
  else if c >= 'a' && c <= 'f' then Char.code c - 87
  else Char.code c - 55

(* ── Percent-encoding, by the standard's sets ── *)

let c0 c = c < ' ' || c > '~'
let fragment_set c = c0 c || c = ' ' || c = '"' || c = '<' || c = '>' || c = '`'
let query_set c = c0 c || c = ' ' || c = '"' || c = '#' || c = '<' || c = '>'
let special_query_set c = query_set c || c = '\''
let path_set c = query_set c || c = '?' || c = '^' || c = '`' || c = '{' || c = '}'

let userinfo_set c =
  path_set c || c = '/' || c = ':' || c = ';' || c = '=' || c = '@' || c = '[' || c = '\\'
  || c = ']' || c = '|'

let encode set s =
  if not (String.exists set s) then s
  else begin
    let b = Buffer.create (String.length s + 16) in
    String.iter
      (fun c -> if set c then Printf.bprintf b "%%%02X" (Char.code c) else Buffer.add_char b c)
      s;
    Buffer.contents b
  end

let percent_encode keep s =
  if String.for_all keep s then s
  else
    let b = Buffer.create (String.length s + 8) in
    String.iter
      (fun c -> if keep c then Buffer.add_char b c else Printf.bprintf b "%%%02X" (Char.code c))
      s;
    Buffer.contents b

let unreserved = function
  | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '.' | '_' | '~' -> true
  | _ -> false

let percent_encode_segment =
  percent_encode (function
    | '!' | '$' | '&' | '\'' | '(' | ')' | '*' | '+' | ',' | ';' | '=' | ':' | '@' -> true
    | c -> unreserved c)

(* A query's own delimiters (&, =, +, #) are escaped; "/" ":" "@" read the same either way. *)
let percent_encode_component =
  percent_encode (function '/' | ':' | '@' -> true | c -> unreserved c)

let percent_decode s =
  if not (String.contains s '%') then s
  else begin
    let n = String.length s in
    let b = Buffer.create n in
    let i = ref 0 in
    while !i < n do
      if s.[!i] = '%' && !i + 2 < n && hex s.[!i + 1] && hex s.[!i + 2] then begin
        Buffer.add_char b (Char.chr ((16 * hex_value s.[!i + 1]) + hex_value s.[!i + 2]));
        i := !i + 3
      end
      else begin
        Buffer.add_char b s.[!i];
        incr i
      end
    done;
    Buffer.contents b
  end

let%test "a segment keeps its delimiters and escapes the rest" =
  percent_encode_segment "my photo#1?.html" = "my%20photo%231%3F.html"
  && percent_encode_segment "a,b=c@d" == "a,b=c@d"
  && percent_decode (percent_encode_segment "caf\xc3\xa9 x") = "caf\xc3\xa9 x"

(* application/x-www-form-urlencoded: "+" is a space, and a malformed escape is no value at all. *)
let form_decode s =
  let n = String.length s in
  let b = Buffer.create n in
  let rec go i =
    if i >= n then Some (Buffer.contents b)
    else
      match s.[i] with
      | '+' ->
          Buffer.add_char b ' ';
          go (i + 1)
      | '%' when i + 2 < n && hex s.[i + 1] && hex s.[i + 2] ->
          Buffer.add_char b (Char.chr ((16 * hex_value s.[i + 1]) + hex_value s.[i + 2]));
          go (i + 3)
      | '%' -> None
      | c ->
          Buffer.add_char b c;
          go (i + 1)
  in
  go 0

let%test "percent-decoding: lenient for paths, strict for form data" =
  percent_decode "my%20photo.jpg" = "my photo.jpg"
  && percent_decode "100%.png" = "100%.png"
  && percent_decode "%zz%41" = "%zzA"
  && percent_decode "a%2" = "a%2"
  && percent_decode "%e2%82%ac" = "\xe2\x82\xac"
  && form_decode "a+b%21" = Some "a b!"
  && form_decode "50%" = None

(* ── Hosts ── *)

let forbidden_host c =
  match c with
  | '\000' | '\t' | '\n' | '\r' | ' ' | '#' | '/' | ':' | '<' | '>' | '?' | '@' | '[' | '\\' | ']'
  | '^' | '|' ->
      true
  | _ -> false

let forbidden_domain c = forbidden_host c || c < ' ' || c = '%' || c = '\127'

(* A dotted part as the IPv4 parser reads it: hexadecimal after 0x, octal after a leading 0. *)
let ipv4_number part =
  let n = String.length part in
  let base, start =
    if n >= 2 && part.[0] = '0' && (part.[1] = 'x' || part.[1] = 'X') then (16, 2)
    else if n >= 2 && part.[0] = '0' then (8, 1)
    else (10, 0)
  in
  if start = n then Some 0
  else begin
    let v = ref 0 and ok = ref true in
    for i = start to n - 1 do
      let c = part.[i] in
      let d =
        if base = 16 && hex c then hex_value c
        else if digit c && Char.code c - 48 < base then Char.code c - 48
        else (
          ok := false;
          0)
      in
      (* Saturate: any part this large fails the range check below. *)
      if !v < 1 lsl 40 then v := (!v * base) + d
    done;
    if !ok then Some !v else None
  end

let parts host =
  let ps = String.split_on_char '.' host in
  match List.rev ps with "" :: (_ :: _ as rest) -> List.rev rest | _ -> ps

let ends_in_number host =
  match List.rev (parts host) with
  | last :: _ when last <> "" ->
      String.for_all digit last
      || String.length last >= 2
         && last.[0] = '0'
         && (last.[1] = 'x' || last.[1] = 'X')
         && String.for_all hex (String.sub last 2 (String.length last - 2))
  | _ -> false

let ipv4 host =
  let ps = parts host in
  if List.length ps > 4 || List.mem "" ps then fail "an IPv4 address with an empty or fifth part";
  let nums =
    List.map
      (fun p ->
        match ipv4_number p with Some v -> v | None -> fail "an IPv4 part that is not a number")
      ps
  in
  let k = List.length nums in
  let rec go acc i = function
    | [] -> acc
    | [ last ] ->
        if last >= 1 lsl (8 * (5 - k)) then fail "an IPv4 address out of range";
        acc + last
    | x :: rest ->
        if x > 255 then fail "an IPv4 part over 255";
        go (acc + (x lsl (8 * (3 - i)))) (i + 1) rest
  in
  let v = go 0 0 nums in
  Printf.sprintf "%d.%d.%d.%d"
    ((v lsr 24) land 255)
    ((v lsr 16) land 255)
    ((v lsr 8) land 255)
    (v land 255)

(* The standard's IPv6 parser, with an IPv4 tail, and the canonical (compressed) serialisation. *)
let ipv6 s =
  let n = String.length s in
  let a = Array.make 8 0 in
  let piece = ref 0 and compress = ref (-1) and p = ref 0 in
  let at i = if i < n then s.[i] else '\000' in
  if at 0 = ':' then begin
    if at 1 <> ':' then fail "an IPv6 address that starts with a single colon";
    p := 2;
    incr piece;
    compress := !piece
  end;
  let stop = ref false in
  while (not !stop) && !p < n do
    if !piece = 8 then fail "an IPv6 address with too many parts";
    if at !p = ':' then begin
      if !compress >= 0 then fail "an IPv6 address with two ::";
      incr p;
      incr piece;
      compress := !piece
    end
    else begin
      let v = ref 0 and len = ref 0 in
      while !len < 4 && hex (at !p) do
        v := (!v * 16) + hex_value (at !p);
        incr p;
        incr len
      done;
      if at !p = '.' then begin
        if !len = 0 then fail "an IPv6 address with an empty IPv4 part";
        p := !p - !len;
        if !piece > 6 then fail "an IPv6 address with its IPv4 part too late";
        let seen = ref 0 in
        while !p < n do
          let value = ref (-1) in
          if !seen > 0 then
            if at !p = '.' && !seen < 4 then incr p else fail "a bad IPv4 part in IPv6";
          if not (digit (at !p)) then fail "a bad IPv4 part in IPv6";
          while digit (at !p) do
            let d = Char.code (at !p) - 48 in
            if !value = -1 then value := d
            else if !value = 0 then fail "a leading zero in an IPv4 part of IPv6"
            else value := (!value * 10) + d;
            if !value > 255 then fail "an IPv4 part over 255 in IPv6";
            incr p
          done;
          a.(!piece) <- (a.(!piece) * 256) + !value;
          incr seen;
          if !seen = 2 || !seen = 4 then incr piece
        done;
        if !seen <> 4 then fail "an IPv4 part of IPv6 without four numbers";
        stop := true
      end
      else begin
        if at !p = ':' then begin
          incr p;
          if !p >= n then fail "an IPv6 address that ends in a colon"
        end
        else if !p < n then fail "a character an IPv6 address cannot have";
        a.(!piece) <- !v;
        incr piece
      end
    end
  done;
  if !compress >= 0 then begin
    let swaps = ref (!piece - !compress) in
    piece := 7;
    while !piece <> 0 && !swaps > 0 do
      let j = !compress + !swaps - 1 in
      let t = a.(!piece) in
      a.(!piece) <- a.(j);
      a.(j) <- t;
      decr piece;
      decr swaps
    done
  end
  else if !piece <> 8 then fail "an IPv6 address with too few parts";
  (* The first longest run of two or more zero pieces is written as ::. *)
  let best = ref (-1) and best_len = ref 1 in
  let i = ref 0 in
  while !i < 8 do
    if a.(!i) = 0 then begin
      let j = ref !i in
      while !j < 8 && a.(!j) = 0 do
        incr j
      done;
      if !j - !i > !best_len then begin
        best := !i;
        best_len := !j - !i
      end;
      i := !j
    end
    else incr i
  done;
  let b = Buffer.create 40 in
  let i = ref 0 in
  while !i < 8 do
    if !i = !best then begin
      Buffer.add_string b (if !i = 0 then "::" else ":");
      i := !i + !best_len
    end
    else begin
      Buffer.add_string b (Printf.sprintf "%x" a.(!i));
      if !i < 7 then Buffer.add_char b ':';
      incr i
    end
  done;
  Buffer.contents b

let parse_host ~special s =
  let n = String.length s in
  if n > 0 && s.[0] = '[' then
    if s.[n - 1] <> ']' then fail "an IPv6 host without its closing ]"
    else Ipv6 (ipv6 (String.sub s 1 (n - 2)))
  else if not special then
    if String.exists (fun c -> forbidden_host c) s then fail "a host with a forbidden character"
    else if s = "" then Empty
    else Opaque (encode c0 s)
  else begin
    let d = percent_decode s in
    if d = "" then fail "an empty host";
    if not (String.is_valid_utf_8 d) then fail "a host that is not valid UTF-8";
    let d = String.lowercase_ascii d in
    if String.exists forbidden_domain d then fail "a host with a forbidden character";
    if ends_in_number d then Ipv4 (ipv4 d) else Domain d
  end

let host_text = function Domain d | Ipv4 d | Opaque d -> d | Ipv6 a -> "[" ^ a ^ "]" | Empty -> ""

(* ── Paths ── *)

let single_dot s = s = "." || Text.equal_ci s "%2e"

let double_dot s =
  s = ".." || Text.equal_ci s ".%2e" || Text.equal_ci s "%2e." || Text.equal_ci s "%2e%2e"

(* The path state: [rest] after its leading separator, onto [segs] (reversed); every segment is
   percent-encoded, dot segments are resolved. *)
let path_segments ~special segs rest =
  let n = String.length rest in
  let sep c = c = '/' || (special && c = '\\') in
  let segs = ref segs in
  let start = ref 0 in
  for i = 0 to n do
    if i = n || sep rest.[i] then begin
      let buf = String.sub rest !start (i - !start) in
      let last = i = n in
      if double_dot buf then begin
        (match !segs with _ :: r -> segs := r | [] -> ());
        if last then segs := "" :: !segs
      end
      else if single_dot buf then (if last then segs := "" :: !segs)
      else segs := encode path_set buf :: !segs;
      start := i + 1
    end
  done;
  !segs

let join segs = String.concat "" (List.rev_map (fun s -> "/" ^ s) segs)

(* A serialised path back into its segments, reversed. *)
let segments_of path = if path = "" then [] else List.rev (List.tl (String.split_on_char '/' path))

(* ── The parser ── *)

let trim s =
  let n = String.length s in
  let i = ref 0 and j = ref (n - 1) in
  while !i < n && s.[!i] <= ' ' do
    incr i
  done;
  while !j >= !i && s.[!j] <= ' ' do
    decr j
  done;
  let s = String.sub s !i (!j - !i + 1) in
  if String.exists (fun c -> c = '\t' || c = '\n' || c = '\r') s then
    String.concat ""
      (String.split_on_char '\t' s
      |> List.concat_map (String.split_on_char '\n')
      |> List.concat_map (String.split_on_char '\r'))
  else s

let scheme_end s =
  let n = String.length s in
  if n = 0 || not (alpha s.[0]) then None
  else begin
    let i = ref 1 in
    while
      !i < n && (alpha s.[!i] || digit s.[!i] || s.[!i] = '+' || s.[!i] = '-' || s.[!i] = '.')
    do
      incr i
    done;
    if !i < n && s.[!i] = ':' then Some !i else None
  end

(* Splits [s] from [i] into what comes before ?, the query, the fragment. *)
let tail s i =
  let n = String.length s in
  let hash = match String.index_from_opt s i '#' with Some h -> h | None -> n in
  let q = match String.index_from_opt s i '?' with Some q when q < hash -> q | _ -> hash in
  let before = String.sub s i (q - i) in
  let query = if q < hash then Some (String.sub s (q + 1) (hash - q - 1)) else None in
  let fragment = if hash < n then Some (String.sub s (hash + 1) (n - hash - 1)) else None in
  (before, query, fragment)

let finish ~scheme ?(username = "") ?(password = "") ?host ?port ~path ?(opaque = false) query
    fragment =
  let sp = is_special scheme in
  {
    scheme;
    username;
    password;
    host;
    port = (match port with Some p when Some p = default_port scheme -> None | p -> p);
    path;
    opaque;
    query = Option.map (encode (if sp then special_query_set else query_set)) query;
    fragment = Option.map (encode fragment_set) fragment;
  }

(* An authority and what follows, from [s] at [i]: the standard's authority, host and port states,
   then the path. *)
let authority ~scheme s i =
  let sp = is_special scheme in
  let n = String.length s in
  let stop c = c = '/' || c = '?' || c = '#' || (sp && c = '\\') in
  let e = ref i in
  while !e < n && not (stop s.[!e]) do
    incr e
  done;
  let auth = String.sub s i (!e - i) in
  let userinfo, hostport =
    match String.rindex_opt auth '@' with
    | Some k -> (Some (String.sub auth 0 k), String.sub auth (k + 1) (String.length auth - k - 1))
    | None -> (None, auth)
  in
  let username, password =
    match userinfo with
    | None -> ("", "")
    | Some u -> (
        match String.index_opt u ':' with
        | Some c ->
            ( encode userinfo_set (String.sub u 0 c),
              encode userinfo_set (String.sub u (c + 1) (String.length u - c - 1)) )
        | None -> (encode userinfo_set u, ""))
  in
  if userinfo <> None && hostport = "" then fail "credentials without a host";
  (* The port follows the first colon outside brackets. *)
  let host_s, port_s =
    let in_brackets = ref false and split = ref (-1) in
    String.iteri
      (fun k c ->
        if !split < 0 then
          if c = '[' then in_brackets := true
          else if c = ']' then in_brackets := false
          else if c = ':' && not !in_brackets then split := k)
      hostport;
    if !split < 0 then (hostport, None)
    else
      ( String.sub hostport 0 !split,
        Some (String.sub hostport (!split + 1) (String.length hostport - !split - 1)) )
  in
  if sp && host_s = "" then fail "a URL without a host";
  let host = parse_host ~special:sp host_s in
  let port =
    match port_s with
    | None | Some "" -> None
    | Some p ->
        if not (String.for_all digit p) then fail "a port that is not a number";
        if String.length p > 5 || int_of_string p > 65535 then fail "a port over 65535";
        Some (int_of_string p)
  in
  let before, query, fragment = tail s !e in
  let segs =
    if before = "" then if sp then [ "" ] else []
    else path_segments ~special:sp [] (String.sub before 1 (String.length before - 1))
  in
  finish ~scheme ~username ~password ~host ?port ~path:(join segs) query fragment

(* A relative reference against [base] (the standard's relative state). *)
let relative ~base s =
  let sp = is_special base.scheme in
  let sep c = c = '/' || (sp && c = '\\') in
  let n = String.length s in
  let mk ~path query fragment =
    finish ~scheme:base.scheme ~username:base.username ~password:base.password ?host:base.host
      ?port:base.port ~path query fragment
  in
  if n = 0 then { base with fragment = None }
  else if s.[0] = '#' then
    { base with fragment = Some (encode fragment_set (String.sub s 1 (n - 1))) }
  else if s.[0] = '?' then
    let _, query, fragment = tail s 0 in
    mk ~path:base.path query fragment
  else if sep s.[0] && n > 1 && sep s.[1] then
    if sp then begin
      let i = ref 2 in
      while !i < n && sep s.[!i] do
        incr i
      done;
      authority ~scheme:base.scheme s !i
    end
    else authority ~scheme:base.scheme s 2
  else
    let before, query, fragment = tail s 0 in
    let segs =
      if before <> "" && sep before.[0] then
        path_segments ~special:sp [] (String.sub before 1 (String.length before - 1))
      else
        let parent = match segments_of base.path with _ :: r -> r | [] -> [] in
        path_segments ~special:sp parent before
    in
    mk ~path:(join segs) query fragment

let file ~base s i =
  let n = String.length s in
  let sep c = c = '/' || c = '\\' in
  let base = match base with Some b when b.scheme = "file" -> Some b | _ -> None in
  if i + 1 < n && sep s.[i] && sep s.[i + 1] then begin
    let e = ref (i + 2) in
    while !e < n && not (sep s.[!e] || s.[!e] = '?' || s.[!e] = '#') do
      incr e
    done;
    let h = String.sub s (i + 2) (!e - i - 2) in
    let host =
      if h = "" || Text.equal_ci h "localhost" then Empty else parse_host ~special:true h
    in
    let before, query, fragment = tail s !e in
    let rest = if before = "" then "" else String.sub before 1 (String.length before - 1) in
    finish ~scheme:"file" ~host ~path:(join (path_segments ~special:true [] rest)) query fragment
  end
  else
    match base with
    | Some b when i >= n || not (sep s.[i]) -> relative ~base:b (String.sub s i (n - i))
    | _ ->
        let before, query, fragment = tail s i in
        let rest =
          if before <> "" && sep before.[0] then String.sub before 1 (String.length before - 1)
          else before
        in
        let host = match base with Some { host = Some h; _ } -> h | _ -> Empty in
        finish ~scheme:"file" ~host
          ~path:(join (path_segments ~special:true [] rest))
          query fragment

let parse_exn ?base s =
  let s = trim s in
  match scheme_end s with
  | Some e ->
      let scheme = String.lowercase_ascii (String.sub s 0 e) in
      let n = String.length s in
      let i = e + 1 in
      let sep c = c = '/' || c = '\\' in
      if scheme = "file" then file ~base s i
      else if is_special scheme then (
        match base with
        | Some b when b.scheme = scheme && not (i < n && sep s.[i]) ->
            relative ~base:b (String.sub s i (n - i))
        | _ ->
            let j = ref i in
            while !j < n && sep s.[!j] do
              incr j
            done;
            authority ~scheme s !j)
      else if i + 1 < n && s.[i] = '/' && s.[i + 1] = '/' then authority ~scheme s (i + 2)
      else if i < n && s.[i] = '/' then
        let before, query, fragment = tail s i in
        finish ~scheme
          ~path:
            (join
               (path_segments ~special:false [] (String.sub before 1 (String.length before - 1))))
          query fragment
      else
        let before, query, fragment = tail s i in
        finish ~scheme ~path:(encode c0 before) ~opaque:true query fragment
  | None -> (
      match base with
      | None -> fail "a relative URL with nothing to resolve it against"
      | Some b when b.opaque ->
          if String.length s > 0 && s.[0] = '#' then
            { b with fragment = Some (encode fragment_set (String.sub s 1 (String.length s - 1))) }
          else fail "a relative URL against a base that cannot have one"
      | Some b when b.scheme = "file" -> file ~base s 0
      | Some b -> relative ~base:b s)

let parse ?base s = match parse_exn ?base s with u -> Ok u | exception Fail m -> Error m
let host_string u = match u.host with Some h -> host_text h | None -> ""
let without_fragment u = { u with fragment = None }

let href u =
  let b = Buffer.create 64 in
  Buffer.add_string b u.scheme;
  Buffer.add_char b ':';
  (match u.host with
  | Some h ->
      Buffer.add_string b "//";
      if u.username <> "" || u.password <> "" then begin
        Buffer.add_string b u.username;
        if u.password <> "" then (
          Buffer.add_char b ':';
          Buffer.add_string b u.password);
        Buffer.add_char b '@'
      end;
      Buffer.add_string b (host_text h);
      Option.iter (fun p -> Printf.bprintf b ":%d" p) u.port
  | None ->
      if (not u.opaque) && String.length u.path > 1 && u.path.[0] = '/' && u.path.[1] = '/' then
        Buffer.add_string b "/.");
  Buffer.add_string b u.path;
  Option.iter
    (fun q ->
      Buffer.add_char b '?';
      Buffer.add_string b q)
    u.query;
  Option.iter
    (fun f ->
      Buffer.add_char b '#';
      Buffer.add_string b f)
    u.fragment;
  Buffer.contents b

(* ── Tests: cases from the web-platform-tests URL data, and properties ── *)

let%fixture h ?base s =
  let base = Option.map (fun b -> match parse b with Ok u -> u | Error e -> failwith e) base in
  match parse ?base s with Ok u -> href u | Error _ -> "FAIL"

let%test "absolute URLs serialise as browsers write them" =
  List.for_all
    (fun (i, o) -> h i = o)
    [
      ("http://example.com", "http://example.com/");
      ("HTTPS://EXAMPLE.com:443/a/./b/../c?Q#F", "https://example.com/a/c?Q#F");
      ("https://example.com:8443", "https://example.com:8443/");
      ("  https://x.dev/a b\t\n  ", "https://x.dev/a%20b");
      ("http:\\\\x.dev\\a\\b", "http://x.dev/a/b");
      ("https://user:p%40ss@x.dev/", "https://user:p%40ss@x.dev/");
      ("https://u@x.dev", "https://u@x.dev/");
      ("https://x.dev/ä?ä#ä", "https://x.dev/%C3%A4?%C3%A4#%C3%A4");
      ("https://x.dev/a?b'c", "https://x.dev/a?b%27c");
      ("foo://x.dev/a?b'c", "foo://x.dev/a?b'c");
      ("https://x.dev/%2e%2E/a/.%2e/b", "https://x.dev/b");
      ("https://x.dev/a/..", "https://x.dev/");
      ("https://x.dev/a/.", "https://x.dev/a/");
      ("mailto:Ann@x.dev?subject=Hi there", "mailto:Ann@x.dev?subject=Hi%20there");
      ("tel:+49 30 123", "tel:+49 30 123");
      ("data:text/plain,a b", "data:text/plain,a b");
      ("javascript:alert(1)", "javascript:alert(1)");
      ("foo:/a/../b", "foo:/b");
      ("foo://", "foo://");
      ("foo:///a", "foo:///a");
      ("web+demo:/.//not-a-host/", "web+demo:/.//not-a-host/");
      ("file:///C:/a/b", "file:///C:/a/b");
      ("file://localhost/etc", "file:///etc");
    ]

let%test "hosts: IPv4 in legacy forms, IPv6 compressed, forbidden characters refused" =
  List.for_all
    (fun (i, o) -> h i = o)
    [
      ("http://0x7f.1/", "http://127.0.0.1/");
      ("http://2130706433/", "http://127.0.0.1/");
      ("http://192.168.0.257/", "FAIL");
      ("http://0300.0250.0.1/", "http://192.168.0.1/");
      ("http://1.2.3.4.5/", "FAIL");
      ("http://[0:0:0:0:0:0:0:1]/", "http://[::1]/");
      ("http://[2001:DB8::0:1]:80/", "http://[2001:db8::1]/");
      ("http://[::ffff:192.168.0.1]/", "http://[::ffff:c0a8:1]/");
      ("http://[1:2:3:4:5:6:7:8:9]/", "FAIL");
      ("http://[::1/", "FAIL");
      ("http://exa mple.com/", "FAIL");
      ("http://a<b/", "FAIL");
      ("http://ex%41mple.com/", "http://example.com/");
      ("http://münchen.de/", "http://münchen.de/");
      ("https://x.dev:65536/", "FAIL");
      ("https://x.dev:8a/", "FAIL");
      ("https://x.dev:/", "https://x.dev/");
      ("http:///", "FAIL");
      ("https://@/", "FAIL");
      ("foo://exa mple/", "FAIL");
    ]

let%test "relative URLs resolve against their base" =
  let base = "https://x.dev/a/b/c?q#f" in
  List.for_all
    (fun (i, o) -> h ~base i = o)
    [
      ("d", "https://x.dev/a/b/d");
      ("../d", "https://x.dev/a/d");
      ("../../../../d", "https://x.dev/d");
      ("/d", "https://x.dev/d");
      ("//y.dev/d", "https://y.dev/d");
      ("\\\\y.dev\\d", "https://y.dev/d");
      ("?z", "https://x.dev/a/b/c?z");
      ("#z", "https://x.dev/a/b/c?q#z");
      ("", "https://x.dev/a/b/c?q");
      (".", "https://x.dev/a/b/");
      ("https:d", "https://x.dev/a/b/d");
      ("http:d", "http://d/");
      ("mailto:a@b.c", "mailto:a@b.c");
    ]
  && h "d" = "FAIL"
  && h ~base:"mailto:a@b.c" "x" = "FAIL"
  && h ~base:"mailto:a@b.c" "#x" = "mailto:a@b.c#x"

let%test "the parts: special, hosts, ports, opaque paths" =
  match (parse "https://U:P@[::1]:8443/p?q#f", parse "https://x.dev:443/", parse "mailto:a@b") with
  | Ok a, Ok b, Ok m ->
      special a
      && host_string a = "[::1]"
      && a.port = Some 8443 && a.username = "U" && a.path = "/p" && a.query = Some "q"
      && a.fragment = Some "f"
      && href (without_fragment a) = "https://U:P@[::1]:8443/p?q"
      && b.port = None
      && (not (special m))
      && m.opaque && m.host = None && m.path = "a@b"
      && default_port "wss" = Some 443
  | _ -> false

let%prop "never raises; an href parses back to itself [budget 300ms: 300 inputs]" =
  let gen =
    Fennec_hunt_prop.Gen.(
      oneof
        [
          string;
          map (fun (a, b) -> "https://" ^ a ^ "/" ^ b) (pair string string);
          map (fun s -> "http://[" ^ s ^ "]/") string;
          map (fun s -> "foo:" ^ s) string;
        ])
  in
  Fennec_hunt_prop.forall ~count:300 gen (fun s ->
      match parse s with
      | Error _ -> true
      | Ok u -> ( match parse (href u) with Ok v -> href v = href u | Error _ -> false))

let reserved_host h =
  let h = String.lowercase_ascii (String.trim h) in
  let h = if String.ends_with ~suffix:"." h then String.sub h 0 (String.length h - 1) else h in
  let under d = h = d || String.ends_with ~suffix:("." ^ d) h in
  h <> ""
  && List.exists under
       [
         "example.com";
         "example.net";
         "example.org";
         "example";
         "invalid";
         "test";
         "localhost";
         "local";
         "home.arpa";
       ]

let reserved_email e =
  match String.rindex_opt e '@' with
  | Some k -> reserved_host (String.sub e (k + 1) (String.length e - k - 1))
  | None -> false

let%test "reserved hosts and addresses: the RFC names, not hosts that merely contain them" =
  List.for_all reserved_host
    [
      "example.com";
      "WWW.Example.org";
      "a.b.example.net";
      "site.invalid";
      "x.test";
      "localhost";
      "printer.local";
      "example.com.";
      "nas.home.arpa";
      "docs.example";
    ]
  && (not
        (List.exists reserved_host
           [ ""; "example.co"; "myexample.com"; "test.com"; "localhost.dev"; "examples.org" ]))
  && reserved_email "ann@example.invalid"
  && reserved_email "x@Sub.Example.COM"
  && not (reserved_email "ann@uni-kiel.de" || reserved_email "example.com")
