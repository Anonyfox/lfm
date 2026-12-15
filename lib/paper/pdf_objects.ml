open Lfm_base

(* A PDF's objects as the metadata needs them: an object's dictionary or stream by its number,
   in the file or inside an object stream, its stream inflated when deflated. *)
type pdf_file = { raw : string; streams : (int * string) list  (** Object streams' objects. *) }

let is_digit c = c >= '0' && c <= '9'

(* The number before " 0 R" after [key] in [text]: "/Metadata 12 0 R". *)
let reference text key =
  let n = String.length text in
  let rec go from =
    match Text.find ~from text key with
    | None -> None
    | Some k ->
        let i = ref (k + String.length key) in
        if
          !i < n
          && ((text.[!i] >= 'a' && text.[!i] <= 'z') || (text.[!i] >= 'A' && text.[!i] <= 'Z'))
        then go !i
        else (
          while !i < n && (text.[!i] = ' ' || text.[!i] = '\n' || text.[!i] = '\r') do
            incr i
          done;
          let a = !i in
          while !i < n && is_digit text.[!i] do
            incr i
          done;
          let num = String.sub text a (!i - a) in
          let rest = String.sub text !i (min 8 (n - !i)) in
          let rest =
            String.concat ""
              (String.split_on_char '\r' (String.concat " " (String.split_on_char '\n' rest)))
          in
          if num <> "" && String.starts_with ~prefix:" 0 R" rest then int_of_string_opt num
          else go !i)
  in
  go 0

(* The stream data after a dictionary at [at]: from "stream" to "endstream", inflated. *)
let stream_data pdf dict_start =
  let n = String.length pdf in
  match Text.find ~from:dict_start pdf "stream" with
  | None -> None
  | Some k ->
      let dict = String.sub pdf dict_start (k - dict_start) in
      let d = k + 6 in
      let d = if d < n && pdf.[d] = '\r' then d + 1 else d in
      let d = if d < n && pdf.[d] = '\n' then d + 1 else d in
      let stop = match Text.find ~from:d pdf "endstream" with Some e -> e | None -> n in
      let data = String.sub pdf d (stop - d) in
      if Text.contains dict "FlateDecode" then
        if String.length data > 2 then
          Result.to_option
            (Zip.inflate ~limit:(8 * 1024 * 1024) (String.sub data 2 (String.length data - 2)))
        else None
      else Some data

(* Where "N 0 obj" starts in the file, a digit not before it. *)
let object_at pdf num =
  let key = string_of_int num ^ " 0 obj" in
  let rec go from =
    match Text.find ~from pdf key with
    | None -> None
    | Some k when k > 0 && is_digit pdf.[k - 1] -> go (k + 1)
    | Some k -> Some (k + String.length key)
  in
  go 0

let pdf_file pdf =
  (* Each object stream's objects, by number: "/N count /First offset", then pairs of numbers. *)
  let rec go from acc count =
    if count > 200 then acc
    else
      match Text.find ~from pdf "/ObjStm" with
      | None -> acc
      | Some k -> (
          let start =
            match Text.find ~from:(max 0 (k - 300)) pdf "<<" with Some d when d < k -> d | _ -> k
          in
          let dict = String.sub pdf start (min 300 (String.length pdf - start)) in
          let num key =
            match Text.find dict key with
            | Some i ->
                let j = ref (i + String.length key) in
                while !j < String.length dict && dict.[!j] = ' ' do
                  incr j
                done;
                let a = !j in
                while !j < String.length dict && is_digit dict.[!j] do
                  incr j
                done;
                int_of_string_opt (String.sub dict a (!j - a))
            | None -> None
          in
          match (stream_data pdf start, num "/N", num "/First") with
          | Some data, Some count_n, Some first when first <= String.length data ->
              let header =
                String.split_on_char ' '
                  (String.trim
                     (String.map
                        (fun c -> if c = '\n' || c = '\r' then ' ' else c)
                        (String.sub data 0 first)))
              in
              let ints = List.filter_map int_of_string_opt (List.filter (( <> ) "") header) in
              let rec pairs = function a :: b :: r -> (a, b) :: pairs r | _ -> [] in
              let ps = List.filteri (fun i _ -> i < count_n) (pairs ints) in
              let objs =
                List.mapi
                  (fun i (o, off) ->
                    let stop =
                      match List.nth_opt ps (i + 1) with
                      | Some (_, o2) -> first + o2
                      | None -> String.length data
                    in
                    let a = first + off in
                    ( o,
                      if a <= stop && stop <= String.length data then String.sub data a (stop - a)
                      else "" ))
                  ps
              in
              go (k + 7) (objs @ acc) (count + 1)
          | _ -> go (k + 7) acc (count + 1))
  in
  { raw = pdf; streams = go 0 [] 0 }

(* An object's dictionary text, and its stream when it has one. *)
let pdf_object f num =
  match object_at f.raw num with
  | Some at ->
      let stop =
        match Text.find ~from:at f.raw "endobj" with Some e -> e | None -> String.length f.raw
      in
      let text = String.sub f.raw at (stop - at) in
      let data = if Text.contains text "stream" then stream_data f.raw at else None in
      Some (text, data)
  | None -> Option.map (fun t -> (t, None)) (List.assoc_opt num f.streams)

(* The document's own metadata: the catalog's /Metadata stream and the trailer's /Info, never
   the XMP of an image placed in it. *)
let pdf_metadata pdf =
  let f = pdf_file pdf in
  let catalog =
    let in_objects = List.find_opt (fun (_, t) -> Text.contains t "/Catalog") f.streams in
    match in_objects with
    | Some (_, t) -> Some t
    | None -> (
        match Text.find pdf "/Catalog" with
        | Some k ->
            let a =
              match Text.find ~from:(max 0 (k - 2000)) pdf "obj" with
              | Some o when o < k -> o
              | _ -> max 0 (k - 400)
            in
            let e =
              match Text.find ~from:k pdf "endobj" with Some e -> e | None -> String.length pdf
            in
            (* The nearest "obj" before it: search backwards. *)
            let rec back i =
              if i < 3 then a else if String.sub pdf (i - 3) 3 = "obj" then i else back (i - 1)
            in
            let a = back k in
            Some (String.sub pdf a (e - a))
        | None -> None)
  in
  let xmp =
    match Option.bind catalog (fun c -> reference c "/Metadata") with
    | Some n -> ( match pdf_object f n with Some (_, Some data) -> data | _ -> "")
    | None -> ""
  in
  let info =
    (* The trailer's /Info, or the cross-reference stream's: the last one in the file. *)
    let rec last from acc =
      match Text.find ~from pdf "/Info" with Some k -> last (k + 5) (Some k) | None -> acc
    in
    match last 0 None with
    | Some k -> (
        match reference (String.sub pdf k (min 40 (String.length pdf - k))) "/Info" with
        | Some n -> ( match pdf_object f n with Some (t, _) -> t | None -> "")
        | None -> "")
    | None -> ""
  in
  (xmp, info)
