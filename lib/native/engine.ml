(* The C boundary: every engine's entry point, the answers they return (still in the engines'
   memory), the framed messages both ways, and strict decoding of their JSON headers. *)
open Lfm_base

(* An engine's answer, still in the engine's memory: read with [answer_sub], given back with
   [answer_release] (or by the GC). *)
external rs_version : unit -> string = "lfm_native_rs_version"
external go_version : unit -> string = "lfm_native_go_version"

type answer

(* A request: its header, then the blobs the header names. The stub lays them out as one frame in the
   engine's memory, so each is copied once. *)
type request = string array

external css_bundle : request -> answer = "lfm_native_css_bundle"
external js_bundle : request -> answer = "lfm_native_js_bundle"
external image_probe : request -> answer = "lfm_native_image_probe"
external image_encode : request -> answer = "lfm_native_image_encode"
external html5_parse : request -> answer = "lfm_native_html5_parse"
external style_compute : request -> answer = "lfm_native_style_compute"
external frames_render : request -> answer = "lfm_native_frames_render"
external pdf_print : request -> answer = "lfm_native_pdf_print"
external pdf_pages : request -> answer = "lfm_native_pdf_pages"
external script_settle : request -> answer = "lfm_native_script_settle"
external regex_scan : request -> answer = "lfm_native_regex_scan"
external predict_measure : request -> answer = "lfm_native_predict_measure"
external recalc_run : request -> answer = "lfm_native_recalc_run"
external xsd_check : request -> answer = "lfm_native_xsd_check"
external xsd_prepare : request -> answer = "lfm_native_xsd_prepare"
external fetch_get : request -> answer = "lfm_native_fetch_get"
external math_render : request -> answer = "lfm_native_math_render"
external bib_parse : request -> answer = "lfm_native_bib_parse"
external bib_format : request -> answer = "lfm_native_bib_format"
external deflate_compress : request -> answer = "lfm_native_deflate_compress"
external watch_start : request -> answer = "lfm_native_watch_start"
external watch_next : request -> answer = "lfm_native_watch_next"
external watch_stop : request -> answer = "lfm_native_watch_stop"
external answer_length : answer -> int = "lfm_native_answer_length" [@@noalloc]
external answer_sub : answer -> int -> int -> string = "lfm_native_answer_sub"
external answer_release : answer -> unit = "lfm_native_answer_release" [@@noalloc]

type problem = { message : string; file : string; line : int; column : int }

(* ── Answers: decoded strictly. A malformed answer, a panic or an engine's own error is an [Error]
   for the caller to report; nothing falls back to an empty default. ── *)

exception Malformed of string

let malformed what = raise (Malformed what)
let fields = function `Assoc l -> l | _ -> malformed "an object was expected"
let opt k v = Strings.assoc_opt k (fields v)
let req k v = match opt k v with Some x -> x | None -> malformed ("no field " ^ k)
let str k v = match req k v with `String s -> s | _ -> malformed (k ^ " is not a string")
let int k v = match req k v with `Int i -> i | _ -> malformed (k ^ " is not an integer")
let bool k v = match req k v with `Bool b -> b | _ -> malformed (k ^ " is not a boolean")

(* Go writes an empty list as [null] when it is nil; both mean "none". *)
let list k v =
  match opt k v with
  | Some (`List l) -> l
  | Some `Null | None -> []
  | _ -> malformed (k ^ " is not a list")

let opt_str k v = match opt k v with Some (`String s) -> Some s | _ -> None

(* Every engine sends all four fields: file "" and line 0 where it knows no position. *)
let problems k v =
  List.map
    (fun p ->
      {
        message = str "message" p;
        file = str "file" p;
        line = int "line" p;
        column = int "column" p;
      })
    (list k v)

(* ── Framed messages (native/rust/src/util.rs): an 8-byte little-endian header length, a JSON
   header, then a blob area. Code travels as raw bytes in the blob area, named in the header as
   [offset, length] in fields ending in _blob; it is never escaped into JSON. ── *)

module Frame = struct
  (* The blobs of a request in the making, newest first, and their length together. *)
  type writer = { mutable length : int; mutable blobs : string list }

  let writer () = { length = 0; blobs = [] }

  let blob w s : Json.t =
    let off = w.length in
    w.length <- off + String.length s;
    w.blobs <- s :: w.blobs;
    `List [ `Int off; `Int (String.length s) ]

  let encode w header : request = Array.of_list (Json.to_string header :: List.rev w.blobs)

  (* Bytes a frame is read from: an engine's answer, or (in tests) a string. Each region read is
     copied out once. *)
  type src = { length : int; sub : int -> int -> string }

  let%fixture of_string s = { length = String.length s; sub = String.sub s }
  let of_answer a = { length = answer_length a; sub = answer_sub a }

  (* The header, and a reader of the blobs it names. *)
  let decode { length = n; sub } =
    if n = 0 then Error "there is no answer"
    else if n < 8 then Error "the answer is shorter than its frame header"
    else
      (* Compared as 64 bits before converting: a length past OCaml's int never wraps around. *)
      let h64 = String.get_int64_le (sub 0 8) 0 in
      if Int64.compare h64 0L < 0 || Int64.compare h64 (Int64.of_int (n - 8)) > 0 then
        Error "the answer's header runs past its end"
      else
        let h = Int64.to_int h64 in
        let blobs = 8 + h in
        let room = n - blobs in
        (* Each bound checked on its own, so no sum can overflow. *)
        let blob v k =
          match req k v with
          | `List [ `Int off; `Int len ]
            when off >= 0 && len >= 0 && off <= room && len <= room - off ->
              sub (blobs + off) len
          | _ -> malformed (k ^ " is not a blob in the answer")
        in
        Result.map (fun header -> (header, blob)) (Json.of_string (sub 8 h))
end

(* An answer decoded by [decode] (given the header and its blob reader), or why there is none. *)
let answered engine src decode =
  Lfm_base.Prof.tally ("answer of " ^ engine) @@ fun () ->
  match Frame.decode src with
  | Error e -> Error (Printf.sprintf "%s answered with an unreadable frame (%s)" engine e)
  | Ok (v, blob) -> (
      (* A header that is JSON but not an object is malformed too: every read is inside the try. *)
      try
        match opt_str "error" v with
        | Some e -> Error (Printf.sprintf "%s failed: %s" engine e)
        | None -> Ok (decode v blob)
      with Malformed what -> Error (Printf.sprintf "%s answered malformed: %s" engine what))

(* One engine call; its answer is given back as soon as it is decoded. *)
let call engine f request decode =
  let a = f request in
  Fun.protect
    ~finally:(fun () -> answer_release a)
    (fun () -> answered engine (Frame.of_answer a) decode)

(* Pair answers with requests by position; a count that differs is a malformed answer. *)
let paired what requests answers =
  if List.length requests <> List.length answers then
    malformed
      (Printf.sprintf "%d %s asked, %d answered" (List.length requests) what (List.length answers));
  List.combine requests answers

(* ── Tests ── *)

let%test "a malformed answer is an error, never an empty default" =
  let framed j =
    let h = Json.to_string j in
    let b = Bytes.create 8 in
    Bytes.set_int64_le b 0 (Int64.of_int (String.length h));
    Frame.of_string (Bytes.to_string b ^ h)
  in
  Result.is_error
    (answered "test"
       (framed (`Assoc [ ("sheets", `List [ `Assoc [] ]) ]))
       (fun v b -> List.map (fun x -> b x "code_blob") (list "sheets" v)))
  && answered "test" (framed (`Assoc [ ("error", `String "panic: boom") ])) (fun _ _ -> ())
     = Error "test failed: panic: boom"
  && Result.is_error (answered "test" (Frame.of_string "short") (fun _ _ -> ()))
  && Result.is_error (answered "test" (framed (`List [])) (fun _ _ -> ()))
  && Result.is_error (answered "test" (framed `Null) (fun _ _ -> ()))
  && Result.is_error
       (answered "test" (Frame.of_string "\255\255\255\255\255\255\255\127{}") (fun _ _ -> ()))

let%test "an answer is read only inside its bounds, and not at all once given back" =
  let a = image_probe [| "{}" |] in
  let n = answer_length a in
  let refused f = match f () with _ -> false | exception Invalid_argument _ -> true in
  n > 8
  && answer_sub a 0 n <> ""
  && refused (fun () -> answer_sub a 1 n)
  && refused (fun () -> answer_sub a (-1) 1)
  && refused (fun () -> answer_sub a 0 max_int)
  &&
  (answer_release a;
   answer_release a;
   answer_length a = 0 && refused (fun () -> answer_sub a 0 1))

let%test "answers nobody released are given back by the GC, from either runtime" =
  let req = [| "{}" |] in
  for _ = 1 to 50 do
    ignore (Sys.opaque_identity (image_probe req));
    ignore (Sys.opaque_identity (js_bundle req))
  done;
  Gc.full_major ();
  (* Still callable afterwards: nothing was freed twice or through a runtime it must not enter. *)
  let a = js_bundle req in
  let ok = answer_length a > 8 in
  answer_release a;
  ok

let%test "frame bounds never overflow: huge lengths and offsets are errors" =
  let frame header blobs =
    let h = Json.to_string header in
    let b = Bytes.create 8 in
    Bytes.set_int64_le b 0 (Int64.of_int (String.length h));
    Bytes.to_string b ^ h ^ blobs
  in
  let huge = Bytes.create 8 in
  Bytes.set_int64_le huge 0 Int64.max_int;
  let blob_of s =
    match Frame.decode (Frame.of_string s) with
    | Ok (v, blob) -> ( try Ok (blob v "b") with Malformed m -> Error m)
    | Error e -> Error e
  in
  Result.is_error (Frame.decode (Frame.of_string ""))
  && Result.is_error (Frame.decode (Frame.of_string (Bytes.to_string huge ^ "{}")))
  && Result.is_error (blob_of (frame (`Assoc [ ("b", `List [ `Int max_int; `Int 2 ]) ]) "xy"))
  && Result.is_error (blob_of (frame (`Assoc [ ("b", `List [ `Int 1; `Int max_int ]) ]) "xy"))
  && blob_of (frame (`Assoc [ ("b", `List [ `Int 1; `Int 1 ]) ]) "xy") = Ok "y"

let%test "OCaml's float functions answer from lfm's math library, the same on every platform" =
  (* Inputs where macOS's and glibc's libraries each answer otherwise than lfm's (src/floats.rs),
     so a system library answering in some binary fails here. *)
  let u k = float k /. 2000. in
  let shifted = 20. *. u 16 in
  List.for_all
    (fun (got, want) -> Int64.equal (Int64.bits_of_float got) want)
    [
      (Float.cbrt (u 5), 0x3fc15f4d44462724L);
      (Float.hypot (u 624) (1. -. u 624), 0x3fe82c8e4b7f1cb6L);
      (sin (20. *. u 48), 0x3fdd8dca3e3b2b34L);
      (u 29 ** 2.4, 0x3f04451cce5b0af4L);
      (exp (shifted -. 10.), 0x3f0beec278926178L);
      (log10 (1000. *. u 793), 0x4004c933b9f9a7e0L);
    ]
