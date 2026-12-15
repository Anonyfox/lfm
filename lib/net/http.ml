(* HTTP/1.1 GET: one request per connection (Connection: close), the response read strictly. *)
open Lfm_base

type io = {
  net : [ `Generic ] Eio.Net.ty Eio.Resource.t;
  clock : float Eio.Time.clock_ty Eio.Resource.t;
}

type response = {
  url : string;
  final : string;
  status : int;
  content_type : string;
  robots : string list;
  body : (string, string) result;
}

exception Failed of string

let fail fmt = Printf.ksprintf (fun s -> raise (Failed s)) fmt
let user_agent = "lfm-check (+https://lfm.cash)"

(* The random generator ocaml-tls needs, set up once per process. *)
let rng = Lfm_base.Shared.once Mirage_crypto_rng_unix.use_default

let tls_config =
  Lfm_base.Shared.once (fun () ->
      match Ca_certs.authenticator () with
      | Error (`Msg m) -> Error ("the system's root certificates cannot be read: " ^ m)
      | Ok authenticator -> (
          match Tls.Config.client ~authenticator () with
          | Ok c -> Ok c
          | Error (`Msg m) -> Error ("TLS cannot be set up: " ^ m)))

(* ── Proxies from the environment ── *)

let env k =
  match Sys.getenv_opt k with
  | Some v when String.trim v <> "" -> Some (String.trim v)
  | _ -> Sys.getenv_opt (String.lowercase_ascii k)

let no_proxy host =
  match env "NO_PROXY" with
  | None -> false
  | Some list ->
      List.exists
        (fun e ->
          let e = String.lowercase_ascii (String.trim e) in
          e = "*"
          || e <> ""
             && (host = e || String.ends_with ~suffix:(if e.[0] = '.' then e else "." ^ e) host))
        (String.split_on_char ',' list)

let proxy (u : Href.t) =
  let host = Href.host_string u in
  if no_proxy host then None
  else
    match env (if u.scheme = "https" then "HTTPS_PROXY" else "HTTP_PROXY") with
    | Some p -> (
        match Href.parse (if Text.contains p "://" then p else "http://" ^ p) with
        | Ok h -> Some h
        | Error _ -> None)
    | None -> None

let port (u : Href.t) =
  match u.port with Some p -> p | None -> if u.scheme = "https" then 443 else 80

(* ── Reading a response ── *)

let read_response r ~per_file =
  let status_line = Eio.Buf_read.line r in
  let status =
    match String.split_on_char ' ' status_line with
    | v :: code :: _ when String.starts_with ~prefix:"HTTP/1." v -> (
        match int_of_string_opt code with
        | Some c -> c
        | None -> fail "the server answered %s, not HTTP" (Text.quote status_line))
    | _ -> fail "the server answered %s, not HTTP" (Text.quote status_line)
  in
  let rec headers acc =
    match Eio.Buf_read.line r with
    | "" -> List.rev acc
    | l -> (
        match String.index_opt l ':' with
        | Some k ->
            headers
              (( String.lowercase_ascii (String.trim (String.sub l 0 k)),
                 String.trim (String.sub l (k + 1) (String.length l - k - 1)) )
              :: acc)
        | None -> headers acc)
  in
  let hs = headers [] in
  let header k = List.assoc_opt k hs in
  let too_big () = fail "it is larger than the %d MiB lfm check reads per file" (per_file lsr 20) in
  let body () =
    if
      Option.map String.lowercase_ascii (header "transfer-encoding")
      |> Option.fold ~none:false ~some:(fun te -> Text.contains te "chunked")
    then begin
      let b = Buffer.create 65536 in
      let rec chunk () =
        let line = Eio.Buf_read.line r in
        let size =
          match String.index_opt line ';' with Some k -> String.sub line 0 k | None -> line
        in
        (* Hex digits only: OCaml's own reading takes "+", "_" and wraps past max_int to a
           negative size. *)
        let size = String.trim size in
        let hex = function '0' .. '9' | 'a' .. 'f' | 'A' .. 'F' -> true | _ -> false in
        match
          if size <> "" && String.length size <= 15 && String.for_all hex size then
            int_of_string_opt ("0x" ^ size)
          else None
        with
        | None -> fail "the server sent a malformed chunk size %s" (Text.quote line)
        | Some 0 ->
            let rec trailers () = if Eio.Buf_read.line r <> "" then trailers () in
            trailers ()
        | Some n ->
            if Buffer.length b + n > per_file then too_big ();
            Buffer.add_string b (Eio.Buf_read.take n r);
            ignore (Eio.Buf_read.line r);
            chunk ()
      in
      chunk ();
      Buffer.contents b
    end
    else
      match Option.map String.trim (header "content-length") with
      | Some l when l <> "" && String.for_all (function '0' .. '9' -> true | _ -> false) l -> (
          (* Digits only; more of them than fit is more than any file lfm takes. *)
          match Text.natural l with
          | Some n when n <= per_file -> Eio.Buf_read.take n r
          | _ -> too_big ())
      | Some l -> fail "the server sent a malformed Content-Length %s" (Text.quote l)
      | None -> (
          try Eio.Buf_read.take_all r with Eio.Buf_read.Buffer_limit_exceeded -> too_big ())
  in
  (status, hs, body)

(* ── One request ── *)

let request (io : io) ~per_file (u : Href.t) =
  Eio.Switch.run @@ fun sw ->
  let via = proxy u in
  let target_host = Href.host_string u in
  let connect_to = match via with Some p -> p | None -> u in
  let addr =
    match
      Eio.Net.getaddrinfo_stream io.net (Href.host_string connect_to)
        ~service:(string_of_int (port connect_to))
    with
    | a :: _ -> a
    | [] -> fail "%s does not resolve" (Href.host_string connect_to)
  in
  let socket = Eio.Net.connect ~sw io.net addr in
  (* Through a proxy, a tunnel to the server first. *)
  (match via with
  | Some _ ->
      Eio.Flow.copy_string
        (Printf.sprintf "CONNECT %s:%d HTTP/1.1\r\nHost: %s:%d\r\nUser-Agent: %s\r\n\r\n"
           target_host (port u) target_host (port u) user_agent)
        socket;
      let r = Eio.Buf_read.of_flow ~max_size:65536 socket in
      let status, _, _ = read_response r ~per_file in
      if status <> 200 then fail "the proxy refused the tunnel (HTTP %d)" status
  | None -> ());
  let flow =
    if u.scheme = "https" then begin
      rng ();
      match tls_config () with
      | Error e -> fail "%s" e
      | Ok config ->
          let host =
            match Domain_name.of_string target_host with
            | Ok d -> ( match Domain_name.host d with Ok h -> Some h | Error _ -> None)
            | Error _ -> None
          in
          (Tls_eio.client_of_flow config ?host socket :> Eio.Flow.two_way_ty Eio.Resource.t)
    end
    else (socket :> Eio.Flow.two_way_ty Eio.Resource.t)
  in
  let path =
    (if u.path = "" then "/" else u.path) ^ match u.query with Some q -> "?" ^ q | None -> ""
  in
  let host_header =
    if u.port = None then target_host else Printf.sprintf "%s:%d" target_host (port u)
  in
  Eio.Flow.copy_string
    (Printf.sprintf
       "GET %s HTTP/1.1\r\n\
        Host: %s\r\n\
        User-Agent: %s\r\n\
        Accept: text/html,application/xhtml+xml,*/*;q=0.8\r\n\
        Accept-Encoding: identity\r\n\
        Connection: close\r\n\
        \r\n"
       path host_header user_agent)
    flow;
  let r = Eio.Buf_read.of_flow ~max_size:(per_file + 65536) flow in
  let status, headers, body = read_response r ~per_file in
  let body = if status >= 300 && status < 400 then "" else body () in
  (status, headers, body)

let fetch io ~per_file ~timeout url =
  let base = { url; final = ""; status = 0; content_type = ""; robots = []; body = Error "" } in
  let rec go (u : Href.t) hops =
    let status, headers, body = request io ~per_file u in
    match (status, List.assoc_opt "location" headers) with
    | (301 | 302 | 303 | 307 | 308), Some loc -> (
        if hops >= 5 then fail "it redirects more than 5 times"
        else
          match Href.parse ~base:u loc with
          | Ok next when next.scheme = "http" || next.scheme = "https" -> go next (hops + 1)
          | _ -> fail "it redirects to %s, which is not an http(s) URL" (Text.quote loc))
    | _ ->
        {
          base with
          final = Href.href u;
          status;
          content_type = Option.value ~default:"" (List.assoc_opt "content-type" headers);
          robots =
            List.filter_map (fun (k, v) -> if k = "x-robots-tag" then Some v else None) headers;
          body = Ok body;
        }
  in
  match Href.parse (String.trim url) with
  | Ok u when u.scheme = "http" || u.scheme = "https" -> (
      try Eio.Time.with_timeout_exn io.clock timeout (fun () -> go u 0) with
      | Eio.Time.Timeout ->
          { base with body = Error (Printf.sprintf "no answer within %.0f s" timeout) }
      | Failed m -> { base with body = Error m }
      | End_of_file -> { base with body = Error "the connection closed before the answer ended" }
      | Eio.Buf_read.Buffer_limit_exceeded ->
          { base with body = Error "the answer exceeds what lfm check reads" }
      | Eio.Io _ as e -> { base with body = Error (Printexc.to_string e) }
      | Tls_eio.Tls_failure f ->
          let why =
            match f with
            | `Error (`AuthenticationFailure _) ->
                "its certificate is not valid here (expired, self-signed, or for another host)"
            | f ->
                "TLS failed: "
                ^ List.hd (String.split_on_char '\n' (Tls.Engine.string_of_failure f))
          in
          { base with body = Error why }
      (* Anything else a server's answer provokes is this file's error, never the batch's;
         cancellation still ends the fetch. *)
      | Eio.Cancel.Cancelled _ as e -> raise e
      | (Invalid_argument _ | Not_found | Failure _) as e ->
          { base with body = Error ("the answer could not be read: " ^ Printexc.to_string e) })
  | _ -> { base with body = Error (url ^ " is not an http(s) URL") }

let get io ?(per_file = 8 lsl 20) ?(timeout = 15.) urls =
  Eio.Fiber.List.map ~max_fibers:8 (fetch io ~per_file ~timeout) urls

(* ── Tests: a real server on a loopback port ── *)

let%fixture serve handler f =
  Eio_main.run @@ fun env ->
  Eio.Switch.run @@ fun sw ->
  let net = Eio.Stdenv.net env in
  let listening =
    Eio.Net.listen ~sw ~backlog:16 ~reuse_addr:true net (`Tcp (Eio.Net.Ipaddr.V4.loopback, 0))
  in
  let port = match Eio.Net.listening_addr listening with `Tcp (_, p) -> p | _ -> 0 in
  Eio.Fiber.fork_daemon ~sw (fun () ->
      Eio.Net.run_server listening ~on_error:ignore (fun flow _ ->
          let r = Eio.Buf_read.of_flow ~max_size:65536 flow in
          let line = Eio.Buf_read.line r in
          let rec skip () = if Eio.Buf_read.line r <> "" then skip () in
          skip ();
          let path = match String.split_on_char ' ' line with _ :: p :: _ -> p | _ -> "/" in
          Eio.Flow.copy_string (handler path) flow));
  let io = { net :> [ `Generic ] Eio.Net.ty Eio.Resource.t; clock = Eio.Stdenv.clock env } in
  f io (Printf.sprintf "http://127.0.0.1:%d" port)

(* Each request starts one timer, cancelled on completion. Advance the test clock to
   the batch deadline only after the server received /slow and all its siblings
   finished. This exercises the real timeout and cancellation on a live socket. *)
let%fixture batch_clock ~received count =
  let others, done_ = Eio.Promise.create () in
  let remaining = ref count in
  let module Clock = struct
    type t = unit
    type time = float

    let now () = 0.

    let sleep_until () deadline =
      if deadline <> 1. then failwith "unexpected GET deadline";
      Fun.protect ~finally:(fun () ->
          decr remaining;
          if !remaining = 1 then Eio.Promise.resolve done_ ())
      @@ fun () ->
      Eio.Promise.await received;
      Eio.Promise.await others
  end in
  Eio.Resource.T ((), Eio.Time.Pi.clock (module Clock))

let%test
    "GET with sized and chunked bodies, redirects, headers, limits and failures [budget 1500ms: a \
     local server and a timeout]" =
  let received, signal = Eio.Promise.create () in
  serve
    (function
      | "/page" ->
          "HTTP/1.1 200 OK\r\n\
           Content-Type: text/html; charset=utf-8\r\n\
           X-Robots-Tag: noindex\r\n\
           Content-Length: 5\r\n\
           \r\n\
           hello"
      | "/chunked" ->
          "HTTP/1.1 200 OK\r\n\
           Transfer-Encoding: chunked\r\n\
           \r\n\
           3\r\n\
           abc\r\n\
           2;x=1\r\n\
           de\r\n\
           0\r\n\
           \r\n"
      | "/moved" -> "HTTP/1.1 301 Moved\r\nLocation: /page\r\nContent-Length: 0\r\n\r\n"
      | "/loop" -> "HTTP/1.1 302 Found\r\nLocation: /loop\r\n\r\n"
      | "/big" -> "HTTP/1.1 200 OK\r\nContent-Length: 999999999\r\n\r\n"
      | "/eof" -> "HTTP/1.1 200 OK\r\n\r\nuntil the end"
      | "/neg" -> "HTTP/1.1 200 OK\r\nContent-Length: -1\r\n\r\nx"
      | "/wrap" -> "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n7fffffffffffffff\r\nx\r\n"
      | "/slow" ->
          Eio.Promise.resolve signal ();
          Eio.Fiber.await_cancel ()
      | _ -> "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\n\r\n")
    (fun io base ->
      let urls =
        List.map
          (fun p -> base ^ p)
          [
            "/page";
            "/chunked";
            "/moved";
            "/loop";
            "/big";
            "/eof";
            "/nope";
            "/slow";
            "/neg";
            "/wrap";
          ]
      in
      let clock = batch_clock ~received (List.length urls) in
      let batch =
        Eio.Time.with_timeout_exn io.clock 1. (fun () -> get { io with clock } ~timeout:1. urls)
      in
      match batch @ get io [ "ftp://x" ] with
      | [ page; chunked; moved; loop; big; eof; nope; slow; neg; wrap; ftp ] ->
          page.body = Ok "hello" && page.status = 200 && page.robots = [ "noindex" ]
          && page.content_type = "text/html; charset=utf-8"
          && chunked.body = Ok "abcde" && moved.body = Ok "hello"
          && String.ends_with ~suffix:"/page" moved.final
          && Result.is_error loop.body && Result.is_error big.body && eof.body = Ok "until the end"
          && nope.status = 404 && Result.is_error slow.body
          && slow.body = Error "no answer within 1 s"
          && Result.is_error ftp.body
          (* A hostile length is an error of that file, never a crash of the batch. *)
          && Result.is_error neg.body
          && Result.is_error wrap.body
      | _ -> false)
