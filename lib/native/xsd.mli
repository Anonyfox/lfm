(** Schema validation of Office parts (design 6.6, layer 3) with libxml2: every XML part against
    ECMA-376 transitional and the Microsoft extension schemas lfm's writers use
    (native/rust/assets/ooxml). Each format's schemas are compiled once per process, the first time
    a part of that format is checked. Markup compatibility is applied first: namespaces a part
    declares ignorable are removed, and [mc:AlternateContent] becomes its [mc:Fallback]. Excel reads
    a font's properties in its own order, stricter than the transitional schema; that order is
    checked too. *)

type format = Xlsx | Docx | Pptx

val attribution : string
(** The credit the schemas' licences ask for, in one line (native/rust/assets/ooxml/SOURCES.md). *)

type outcome =
  | Checked of Engine.problem list
      (** Validated; each problem with the part's name as [file], its line and column (1-based,
          columns in characters; 0 when unknown) and libxml2's message, which names the element. *)
  | Unchecked of string
      (** The format's schemas declare nothing for the root, in this namespace: a VML drawing,
          custom XML. *)

val prepare : format -> unit
(** [prepare format] starts compiling the format's schemas on the engines' threads and returns at
    once: a deliverable asks before it writes the files it validates, so [validate] waits only for
    what is left of the compile (nothing once it is done, or when another call already did it). *)

val validate : format -> (string * string) list -> ((string * outcome) list, string) result
(** [validate format parts]: each (part name, bytes), in order, with its outcome. Not well-formed
    XML is a problem of its part. One call for all. *)
