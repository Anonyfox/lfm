let safelist =
  [
    "user-agent";
    "disallow";
    "allow";
    "sitemap";
    "crawl-delay";
    "clean-param";
    "host";
    "request-rate";
    "visit-time";
    "noindex";
    "content-signal";
  ]

(* A line's directive and value, [None] for a blank or comment line, or why it is invalid. *)
let parse_line line =
  let line = match String.index_opt line '#' with Some k -> String.sub line 0 k | None -> line in
  let line = String.trim line in
  if line = "" then Ok None
  else
    match String.index_opt line ':' with
    | None -> Error "Syntax not understood"
    | Some k ->
        let name = String.lowercase_ascii (String.trim (String.sub line 0 k)) in
        let value = String.trim (String.sub line (k + 1) (String.length line - k - 1)) in
        if not (List.mem name safelist) then Error "Unknown directive"
        else if name = "sitemap" then
          match Lfm_base.Href.parse value with
          | Error _ -> Error "Invalid sitemap URL"
          | Ok u when not (List.mem u.scheme [ "https"; "http"; "ftp" ]) ->
              Error "Invalid sitemap URL protocol"
          | Ok _ -> Ok (Some (name, value))
        else if name = "user-agent" && value = "" then Error "No user-agent specified"
        else if
          (name = "allow" || name = "disallow")
          && value <> ""
          && value.[0] <> '/'
          && value.[0] <> '*'
        then Error "Pattern should either be empty, start with \"/\" or \"*\""
        else if
          (name = "allow" || name = "disallow")
          &&
          match String.index_opt value '$' with
          | Some k -> k <> String.length value - 1
          | None -> false
        then Error "\"$\" should only be used at the end of the pattern"
        else Ok (Some (name, value))

(* \r\n, \r and \n each end a line. *)
let lines s =
  String.split_on_char '\n'
    (String.map
       (fun c -> if c = '\r' then '\n' else c)
       (Lfm_base.Text.replace_all s ~sub:"\r\n" ~by:"\n"))

let errors s =
  let in_group = ref false in
  List.concat
    (List.mapi
       (fun k line ->
         match parse_line line with
         | Error why -> [ (k + 1, line, why) ]
         | Ok None -> []
         | Ok (Some ("user-agent", _)) ->
             in_group := true;
             []
         | Ok (Some (("allow" | "disallow"), _)) when not !in_group ->
             [ (k + 1, line, "No user-agent specified") ]
         | Ok (Some _) -> [])
       (lines s))

(* ── Tests ── *)

let%test "Lighthouse's robots.txt validation, line by line" =
  errors
    "User-agent: *\nDisallow: /private\nAllow: *.css$\nSitemap: https://x.dev/sitemap.xml\n# note\n"
  = []
  && errors
       "Disallow: /a\n\
        User-agent: *\n\
        Disallow: a\n\
        Noise\n\
        Foo: bar\n\
        Allow: /a$b\n\
        Sitemap: /s.xml\r\n\
        User-agent:"
     = [
         (1, "Disallow: /a", "No user-agent specified");
         (3, "Disallow: a", "Pattern should either be empty, start with \"/\" or \"*\"");
         (4, "Noise", "Syntax not understood");
         (5, "Foo: bar", "Unknown directive");
         (6, "Allow: /a$b", "\"$\" should only be used at the end of the pattern");
         (7, "Sitemap: /s.xml", "Invalid sitemap URL");
         (8, "User-agent:", "No user-agent specified");
       ]
