(* The generated half of copy.machine's corpus (design section 13), through chatoyant. Never shipped.

     dune exec rewrite/train/generate.exe -- prompts         # writes rewrite/train/prompts.jsonl
     dune exec rewrite/train/generate.exe -- claude-submit   # one Message Batch, at half price
     dune exec rewrite/train/generate.exe -- claude-collect  # waits for it, writes the texts
     dune exec rewrite/train/generate.exe -- gpt [--models a,b]

   480 prompts: 8 languages x the 6 genres lfm checks x 5 topics x 2 styles (plain, or asked to sound
   like a person), each sent to one model in turn: Claude Opus 5.5, Sonnet 5.5, Haiku 5.5 and two GPT
   models. Topics avoid those of the reference texts in native/rust/assets/references. Keys come from
   ANTHROPIC_API_KEY and OPENAI_API_KEY. Texts go to ~/.cache/lfm-corpus/generated/<model>.jsonl in
   corpus.ml's format. *)
open Lfm_base

let here = "rewrite/train"
let prompts_file = Filename.concat here "prompts.jsonl"

let out =
  Filename.concat (Option.value ~default:"." (Sys.getenv_opt "HOME")) ".cache/lfm-corpus/generated"

let batch_file = Filename.concat out "claude-batch.json"

let languages =
  [
    ("en", "English");
    ("de", "German");
    ("fr", "French");
    ("es", "Spanish");
    ("it", "Italian");
    ("pt", "Portuguese");
    ("nl", "Dutch");
    ("pl", "Polish");
  ]

let genres =
  [ ("chapter", "a chapter of a practical nonfiction book",
     [ "repairing an old bicycle"; "starting a small vegetable allotment"; "learning to read sheet music as an adult";
       "planning a long-distance hike"; "caring for an older dog" ]);
    ("landing", "the full copy of a landing page selling a product or service",
     [ "a heat pump installation company"; "an online cello course for beginners"; "a kayak rental by a lake";
       "a coworking space in a small town"; "a printable wedding planner" ]);
    ("post", "a blog post",
     [ "what a first marathon taught me"; "choosing a used camera"; "running a board game evening";
       "moving to a new city alone"; "fixing a leaking tap" ]);
    ("product", "the product description and details for an online shop listing",
     [ "a waterproof hiking backpack"; "a hand-thrown ceramic mug set"; "a children's picture book about owls";
       "a restored oak sideboard"; "a set of budgeting spreadsheets for students" ]);
    ("newsletter", "an issue of an email newsletter",
     [ "a local history society"; "a climbing gym"; "a small publisher of travel guides"; "a community orchestra";
       "a cycling repair café" ]);
    ("column", "an opinion column for a regional newspaper",
     [ "night trains coming back"; "why libraries still matter"; "noise in city centres"; "the four-day work week";
       "learning a second language late in life" ]) ]
[@@ocamlformat "disable"]

(* A second round for the languages the first fit caught least (Portuguese, Italian), on new topics
   that the references and the first round do not use. *)
let more_topics =
  [ ("chapter", [ "restoring a wooden boat"; "keeping chickens in a garden"; "learning to swim as an adult";
                  "writing a family history"; "building a simple bookshelf" ]);
    ("landing", [ "a solar panel cleaning service"; "an online drawing course for children"; "a mountain hut booking";
                  "a bicycle courier service"; "a language exchange app" ]);
    ("post", [ "my first year of beekeeping"; "choosing running shoes"; "cooking for a large family";
               "learning to sail"; "repainting a small flat" ]);
    ("product", [ "a cast aluminium camping stove"; "a linen tablecloth"; "a wooden puzzle for toddlers";
                  "a refurbished laptop"; "a printable meal planner" ]);
    ("newsletter", [ "a city botanical garden"; "a rowing club"; "an independent bookshop"; "a choir";
                     "a neighbourhood tool library" ]);
    ("column", [ "tourism in old town centres"; "school meals"; "cycling lanes"; "working from cafés";
                 "the return of vinyl records" ]) ]
[@@ocamlformat "disable"]

let second_round = [ "pt"; "it" ]

let styles =
  [
    ("plain", "");
    ( "human",
      " Write it the way a person who knows the subject would write it, so that it does not read \
       as AI-generated." );
  ]

let models =
  [ "claude-opus-5-5"; "claude-sonnet-5-5"; "claude-haiku-5-5"; "gpt-6-luna"; "gpt-6-sol" ]

type prompt = { id : string; lang : string; genre : string; model : string; text : string }

let all_prompts () =
  let k = ref 0 in
  let round ~tag langs topics_of =
    List.concat_map
      (fun (lang, language) ->
        List.concat_map
          (fun (genre, what, topics) ->
            let topics = topics_of genre topics in
            List.concat
              (List.mapi
                 (fun t topic ->
                   List.map
                     (fun (style, extra) ->
                       let model = List.nth models (!k mod List.length models) in
                       incr k;
                       {
                         id = Printf.sprintf "%s-%s-%s%d-%s" lang genre tag t style;
                         lang;
                         genre;
                         model;
                         text =
                           Printf.sprintf
                             "Write %s about %s, in %s. About 1,200 to 1,500 words. Output only \
                              the text itself, in Markdown.%s"
                             what topic language extra;
                       })
                     styles)
                 topics))
          genres)
      langs
  in
  (* The first round keeps its ids and models; the second continues the rotation. *)
  let first = round ~tag:"" languages (fun _ topics -> topics) in
  first
  @ round ~tag:"r2-"
      (List.filter (fun (l, _) -> List.mem l second_round) languages)
      (fun genre _ -> List.assoc genre more_topics)

let prompt_json p =
  `Assoc
    [
      ("id", `String p.id);
      ("lang", `String p.lang);
      ("genre", `String p.genre);
      ("model", `String p.model);
      ("prompt", `String p.text);
    ]

(* Generated Markdown read exactly as lfm check reads a .md file. *)
let paragraphs text =
  List.map (fun (b : Lfm_lang.Prose.block) -> b.text) (Lfm_lang.Prose.of_markdown text)

let record p model text =
  let family = if String.starts_with ~prefix:"claude" model then "claude" else "gpt" in
  `Assoc
    [
      ("source", `String "generated");
      ("lang", `String p.lang);
      ("group", `String (family ^ "-" ^ model));
      ("genre", `String p.genre);
      ("label", `Int 1);
      ("ref", `String (model ^ " " ^ p.id));
      ("paragraphs", `List (List.map (fun s -> `String s) (paragraphs text)));
    ]

let save model records =
  if records <> [] then begin
    Fs.mkdir_p out;
    let path = Filename.concat out (model ^ ".jsonl") in
    let before = Option.value ~default:"" (Fs.read path) in
    Fs.write_atomic path
      (before ^ String.concat "" (List.map (fun r -> Json.to_string r ^ "\n") records));
    Printf.printf "%d texts added to %s\n%!" (List.length records) path
  end

let load_prompts () =
  match Fs.read prompts_file with
  | None -> failwith "no prompts: run `prompts` first"
  | Some s ->
      List.filter_map
        (fun line ->
          match Json.of_string line with
          | Ok (`Assoc l) ->
              let f k = match List.assoc_opt k l with Some (`String s) -> s | _ -> "" in
              Some
                {
                  id = f "id";
                  lang = f "lang";
                  genre = f "genre";
                  model = f "model";
                  text = f "prompt";
                }
          | _ -> None)
        (String.split_on_char '\n' s)

let key name =
  match Sys.getenv_opt name with
  | Some k when k <> "" -> k
  | _ ->
      prerr_endline (name ^ " is not set in this shell.");
      exit 2

(* Done already: the prompts whose text a model's file holds, so a run resumes where it stopped. *)
let done_refs model =
  match Fs.read (Filename.concat out (model ^ ".jsonl")) with
  | None -> []
  | Some s ->
      List.filter_map
        (fun line ->
          match Json.of_string line with
          | Ok (`Assoc l) -> (
              match List.assoc_opt "ref" l with Some (`String r) -> Some r | _ -> None)
          | _ -> None)
        (String.split_on_char '\n' s)

(* ── Claude, through one Message Batch ── *)

module A = Chatoyant.Provider.Anthropic

let claude f =
  Eio_main.run @@ fun env ->
  let module Http = (val Chatoyant.Http.make ~net:env#net ~clock:env#clock ()) in
  let module C = A.Make_client (Http) in
  let config =
    {
      C.api_key = key "ANTHROPIC_API_KEY";
      base_url = C.default_base_url;
      timeout_ms = Some 300_000;
      beta_headers = [];
    }
  in
  f ~submit:(C.create_message_batch config)
    ~status:(fun batch_id -> C.retrieve_message_batch config ~batch_id)
    ~results:(fun batch_id -> C.message_batch_results config ~batch_id)
    ~sleep:(fun s -> Eio.Time.sleep env#clock s)

let request p =
  {
    A.model = p.model;
    messages = [ { A.message_role = User; message_content = [ Text p.text ] } ];
    system = None;
    system_blocks = [];
    max_tokens = 16_000;
    stream = false;
    temperature = None;
    top_p = None;
    top_k = None;
    stop_sequences = [];
    metadata_user_id = None;
    tools = [];
    tool_choice = None;
    thinking = None;
    cache_control = None;
    extra = [];
  }

let claude_submit () =
  (* Only what no earlier batch delivered: a prompt is paid for once. *)
  let have = Hashtbl.create 512 in
  List.iter
    (fun m -> List.iter (fun r -> Hashtbl.replace have r ()) (done_refs m))
    [ "claude-opus-5-5"; "claude-sonnet-5-5"; "claude-haiku-5-5" ];
  let todo =
    List.filter
      (fun p ->
        String.starts_with ~prefix:"claude" p.model && not (Hashtbl.mem have (p.model ^ " " ^ p.id)))
      (load_prompts ())
  in
  if todo = [] then (
    print_endline "every Claude prompt has its text already";
    exit 0);
  claude @@ fun ~submit ~status:_ ~results:_ ~sleep:_ ->
  match submit (List.map (fun p -> { A.custom_id = p.id; params = request p }) todo) with
  | Error e ->
      prerr_endline ("batch refused: " ^ e.error_message);
      exit 1
  | Ok b ->
      Fs.mkdir_p out;
      Fs.write_atomic batch_file
        (Json.to_string
           (`Assoc [ ("id", `String b.batch_id); ("requests", `Int (List.length todo)) ]));
      Printf.printf "batch %s: %d requests; collect with claude-collect\n" b.batch_id
        (List.length todo)

let claude_collect () =
  let batch_id =
    match Option.bind (Fs.read batch_file) (fun s -> Result.to_option (Json.of_string s)) with
    | Some (`Assoc l) -> (
        match List.assoc_opt "id" l with Some (`String s) -> s | _ -> failwith "no batch id")
    | _ -> failwith ("no batch: run claude-submit first (" ^ batch_file ^ ")")
  in
  let by_id = Hashtbl.create 512 in
  List.iter (fun p -> Hashtbl.replace by_id p.id p) (load_prompts ());
  claude @@ fun ~submit:_ ~status ~results ~sleep ->
  let rec wait () =
    match status batch_id with
    | Ok { processing_status = Ended; _ } -> ()
    | Ok b ->
        Printf.printf "%d processing\n%!" b.request_counts.processing;
        sleep 60.;
        wait ()
    | Error e ->
        prerr_endline e.error_message;
        sleep 60.;
        wait ()
  in
  wait ();
  match results batch_id with
  | Error e ->
      prerr_endline e.error_message;
      exit 1
  | Ok lines ->
      let texts = Hashtbl.create 4 and failed = ref [] in
      List.iter
        (fun (l : A.batch_result_line) ->
          let p = Hashtbl.find by_id l.result_custom_id in
          match l.result with
          | Batch_succeeded r when r.response_stop_reason = Some End_turn ->
              let text =
                String.concat ""
                  (List.filter_map (function A.Text t -> Some t | _ -> None) r.response_content)
              in
              Hashtbl.replace texts p.model
                (record p p.model text :: Option.value ~default:[] (Hashtbl.find_opt texts p.model))
          | _ -> failed := l.result_custom_id :: !failed)
        lines;
      Hashtbl.iter (fun model rs -> save model (List.rev rs)) texts;
      if !failed <> [] then
        Printf.eprintf "%d not used: %s\n" (List.length !failed) (String.concat ", " !failed)

(* ── GPT, eight at a time ── *)

(* A finished answer: OpenAI's chat API says stop, its Responses API completed. *)
let finished = function None | Some ("stop" | "completed" | "end_turn") -> true | Some _ -> false

let gpt names =
  let rename = List.combine [ "gpt-6-luna"; "gpt-6-sol" ] names in
  let model_of p = Option.value ~default:p.model (List.assoc_opt p.model rename) in
  let have = Hashtbl.create 256 in
  List.iter (fun m -> List.iter (fun r -> Hashtbl.replace have r ()) (done_refs m)) names;
  let todo =
    List.filter
      (fun p ->
        String.starts_with ~prefix:"gpt" p.model && not (Hashtbl.mem have (model_of p ^ " " ^ p.id)))
      (load_prompts ())
  in
  ignore (key "OPENAI_API_KEY");
  Printf.printf "%d prompts to run\n%!" (List.length todo);
  Eio_main.run @@ fun env ->
  Eio.Fiber.List.iter ~max_fibers:8
    (fun p ->
      let model = model_of p in
      let ai = Chatoyant.openai ~model ~timeout_ms:300_000 env in
      match Chatoyant.gen_result ai p.text with
      | Ok g when finished g.finish_reason && String.trim g.content <> "" ->
          (* Each text is kept the moment it arrives. *)
          save model [ record p model g.content ]
      | Ok g -> Printf.eprintf "%s: %s\n%!" p.id (Option.value ~default:"" g.finish_reason)
      | Error e -> Printf.eprintf "%s: %s\n%!" p.id (Chatoyant.Error.provider e))
    todo

let () =
  match List.tl (Array.to_list Sys.argv) with
  | [ "prompts" ] ->
      let ps = all_prompts () in
      Fs.write_atomic prompts_file
        (String.concat "" (List.map (fun p -> Json.to_string (prompt_json p) ^ "\n") ps));
      Printf.printf "%d prompts in %s\n" (List.length ps) prompts_file
  | [ "claude-submit" ] -> claude_submit ()
  | [ "claude-collect" ] -> claude_collect ()
  | [ "gpt" ] -> gpt [ "gpt-6-luna"; "gpt-6-sol" ]
  | [ "gpt"; "--models"; m ] -> gpt (String.split_on_char ',' m)
  | _ ->
      prerr_endline
        "usage: generate (prompts | claude-submit | claude-collect | gpt [--models a,b])";
      exit 2
