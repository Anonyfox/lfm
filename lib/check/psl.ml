(* The Public Suffix List's algorithm (publicsuffix.org/list): the prevailing rule is an exception
   rule when one matches, else the matching rule with the most labels, else "*"; the public suffix
   is what it matches, an exception rule's minus its first label. *)
open Lfm_base

let rules =
  lazy
    (let gz = List.assoc "psl" Psl_data.files in
     match Zip.inflate (String.sub gz 10 (String.length gz - 18)) with
     | Ok text ->
         let t = Hashtbl.create 16384 in
         List.iter
           (fun line -> match String.trim line with "" -> () | r -> Hashtbl.replace t r ())
           (String.split_on_char '\n' text);
         t
     | Error e -> failwith ("the built-in Public Suffix List does not decode: " ^ e))

(* How many of the host's last labels its public suffix is. *)
let suffix_labels labels =
  let t = Lazy.force rules in
  let n = Array.length labels in
  let from i = String.concat "." (Array.to_list (Array.sub labels i (n - i))) in
  let exception_ = ref None and longest = ref 1 in
  for i = 0 to n - 1 do
    let name = from i in
    if !exception_ = None && Hashtbl.mem t ("!" ^ name) then exception_ := Some (n - i - 1);
    if Hashtbl.mem t name then longest := max !longest (n - i);
    if i > 0 && Hashtbl.mem t ("*." ^ from i) then longest := max !longest (n - i + 1)
  done;
  match !exception_ with Some k -> k | None -> !longest

let registrable host =
  let host = String.lowercase_ascii host in
  let host =
    if String.ends_with ~suffix:"." host then String.sub host 0 (String.length host - 1) else host
  in
  let labels = Array.of_list (String.split_on_char '.' host) in
  let n = Array.length labels in
  if n <= 1 || Array.exists (( = ) "") labels then host
  else
    let k = suffix_labels labels in
    if k >= n then host
    else String.concat "." (Array.to_list (Array.sub labels (n - k - 1) (k + 1)))

let site (u : Href.t) =
  match u.host with
  | Some (Domain d) -> Some (u.scheme ^ "://" ^ registrable d)
  | Some (Ipv4 a) -> Some (u.scheme ^ "://" ^ a)
  | Some (Ipv6 a) -> Some (u.scheme ^ "://[" ^ a ^ "]")
  | Some (Opaque _ | Empty) | None -> None

let same_site a b = match (site a, site b) with Some x, Some y -> x = y | _ -> false

(* ── Tests ── *)

let%test "registrable domains by the list: ordinary, multi-label, wildcard and exception rules" =
  List.for_all
    (fun (h, want) -> registrable h = want)
    [
      ("www.example.com", "example.com");
      ("example.com", "example.com");
      ("com", "com");
      ("shop.example.co.uk", "example.co.uk");
      ("a.b.anonyfox.github.io", "anonyfox.github.io");
      ("github.io", "github.io");
      (* *.ck is a suffix, !www.ck an exception. *)
      ("x.y.ck", "x.y.ck");
      ("www.ck", "www.ck");
      ("a.www.ck", "www.ck");
      ("localhost", "localhost");
      ("Example.COM.", "example.com");
      (* An unlisted top-level domain is a suffix of its own ("*"). *)
      ("a.b.notalisted", "b.notalisted");
    ]

let%test "sites: scheme and registrable domain, addresses as they are" =
  let u s = Result.get_ok (Href.parse s) in
  same_site (u "https://www.x.dev/a") (u "https://cdn.x.dev/b")
  && (not (same_site (u "https://x.dev/") (u "http://x.dev/")))
  && (not (same_site (u "https://a.github.io/") (u "https://b.github.io/")))
  && site (u "http://127.0.0.1:8080/") = Some "http://127.0.0.1"
  && site (u "mailto:a@b.c") = None
