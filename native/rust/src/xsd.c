/* XML Schema validation of Office parts with libxml2 (vendor/libxml2), the C half of xsd.rs.

   A schema set is compiled once from a driver schema that imports its namespaces; every file it
   imports, directly or not, is served from memory by a resource loader, so nothing is read from disk
   or the network. A part is parsed into a tree whose elements remember the byte offset where the
   parser finished their start tag; markup compatibility (ECMA-376 Part 3) is applied to the tree;
   then the tree is validated. A part that is valid as it stands needs no tree: it is judged while it
   is parsed, and only one that is not goes the long way, which knows where. Every problem goes to a callback with the byte offset of its element
   (or -1) and, for parse errors, the parser's own line and column; warnings are marked as such. */
#define _GNU_SOURCE
#include <libxml/parser.h>
#include <libxml/SAX2.h>
#include <libxml/tree.h>
#include <libxml/xmlerror.h>
#include <libxml/xmlmemory.h>
#include <libxml/xmlschemas.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
  const char *name;
  const unsigned char *data;
  size_t len;
} lfm_xsd_file;

/* A problem: the byte offset of the element it is about (or -1), the parser's line and column (0
   when unknown), libxml2's error code and its message (without the trailing newline). */
typedef void (*lfm_xsd_report)(void *ctx, int64_t offset, int line, int column, int code,
                               int warning, const char *message, size_t message_len);

typedef struct {
  const lfm_xsd_file *files;
  size_t n;
} loader_table;

typedef struct {
  lfm_xsd_report report;
  void *ctx;
} sink;

static const char *basename_of(const char *url) {
  const char *slash = strrchr(url, '/');
  return slash ? slash + 1 : url;
}

/* Serves every schema a driver imports from the table, by the file's name; anything else is not
   found: no file system, no network. */
static xmlParserErrors load(void *data, const char *url, const char *publicId, xmlResourceType type,
                            xmlParserInputFlags flags, xmlParserInput **out) {
  (void)publicId;
  (void)type;
  (void)flags;
  const loader_table *t = data;
  const char *name = basename_of(url);
  for (size_t i = 0; i < t->n; i++) {
    if (strcmp(t->files[i].name, name) == 0) {
      *out = xmlNewInputFromMemory(url, t->files[i].data, t->files[i].len, XML_INPUT_BUF_STATIC);
      return *out ? XML_ERR_OK : XML_ERR_NO_MEMORY;
    }
  }
  return XML_IO_ENOENT;
}

static void pass_on(void *data, const xmlError *err) {
  const sink *s = data;
  if (err == NULL || err->message == NULL) return;
  size_t n = strlen(err->message);
  while (n > 0 && (err->message[n - 1] == '\n' || err->message[n - 1] == ' ')) n--;
  int64_t offset = -1;
  xmlNode *node = err->node;
  /* An attribute's or a text's problem is placed at its element. */
  while (node != NULL && node->type != XML_ELEMENT_NODE) node = node->parent;
  if (node != NULL && node->_private != NULL) offset = (int64_t)(intptr_t)node->_private - 1;
  int line = offset >= 0 ? 0 : err->line;
  int column = offset >= 0 ? 0 : err->int2;
  s->report(s->ctx, offset, line, column, err->code, err->level == XML_ERR_WARNING, err->message, n);
}

/* The engines' allocator (Cargo.toml: mimalloc), linked with them. */
void mi_free(void *p);
void *mi_malloc(size_t n);
void *mi_realloc(void *p, size_t n);
char *mi_strdup(const char *s);

/* Once, before anything else of libxml2: a part is many small allocations, so they are mimalloc's. */
void lfm_xsd_init(void) {
  xmlMemSetup(mi_free, mi_malloc, mi_realloc, mi_strdup);
  xmlInitParser();
}

/* lfm's patch to libxml2 (vendor/libxml2/SOURCES.md): content models built on first use. */
void xmlSchemaLfmSetLazy(xmlSchemaParserCtxt *ctxt, int lazy);

/* The compiled set, or NULL with its errors reported. `lazy`: each complex type's content model
   is built when a part first needs it, not every one now (lfm validates with these); 0 builds them
   all, as libxml2 does, which proves every one builds. */
void *lfm_xsd_compile(const unsigned char *driver, size_t driver_len, const lfm_xsd_file *files,
                      size_t n, int lazy, lfm_xsd_report report, void *ctx) {
  loader_table t = {files, n};
  sink s = {report, ctx};
  xmlSchemaParserCtxt *p = xmlSchemaNewMemParserCtxt((const char *)driver, (int)driver_len);
  if (p == NULL) return NULL;
  xmlSchemaSetResourceLoader(p, load, &t);
  xmlSchemaLfmSetLazy(p, lazy);
  xmlSchemaSetParserStructuredErrors(p, pass_on, &s);
  xmlSchema *schema = xmlSchemaParse(p);
  xmlSchemaFreeParserCtxt(p);
  return schema;
}

void lfm_xsd_free_schema(void *schema) { xmlSchemaFree(schema); }

/* Each element's start: the byte offset where its start tag ends, plus one (0 means none). */
static void start_element(void *ctx, const xmlChar *localname, const xmlChar *prefix,
                          const xmlChar *URI, int nb_namespaces, const xmlChar **namespaces,
                          int nb_attributes, int nb_defaulted, const xmlChar **attributes) {
  xmlSAX2StartElementNs(ctx, localname, prefix, URI, nb_namespaces, namespaces, nb_attributes,
                        nb_defaulted, attributes);
  xmlParserCtxt *p = ctx;
  unsigned long pos = 0;
  if (p->node != NULL && xmlCtxtGetInputPosition(p, -1, NULL, NULL, NULL, &pos) == 0)
    p->node->_private = (void *)(intptr_t)(pos + 1);
}

/* ── Markup compatibility (ECMA-376 Part 3) ──
   Elements and attributes of the namespaces an element declares ignorable (mc:Ignorable) are
   removed with their content, in that element and below; mc:AlternateContent is replaced by the
   content of its mc:Fallback (or removed without one); every mc: attribute goes. What remains is
   what a consumer that understands none of the extensions reads, which is what the schemas
   describe. */

#define MC_URI "http://schemas.openxmlformats.org/markup-compatibility/2006"
#define MC_NS ((const xmlChar *)MC_URI)

typedef struct {
  const xmlChar **ns;
  size_t n, cap;
  /* Replaced mc:AlternateContent elements: freed with the document, since the nodes moved out of
     them still point at namespace declarations they own. */
  xmlNode **graves;
  size_t ngraves, capgraves;
} mc_state;

static int push(void ***v, size_t *n, size_t *cap, void *x) {
  if (*n == *cap) {
    size_t c = *cap ? *cap * 2 : 8;
    void **nv = realloc(*v, c * sizeof(void *));
    if (nv == NULL) return -1;
    *v = nv;
    *cap = c;
  }
  (*v)[(*n)++] = x;
  return 0;
}

static int ignored(const mc_state *st, const xmlNs *ns) {
  if (ns == NULL || ns->href == NULL) return 0;
  if (xmlStrEqual(ns->href, MC_NS)) return 1;
  for (size_t i = 0; i < st->n; i++)
    if (xmlStrEqual(st->ns[i], ns->href)) return 1;
  return 0;
}

static void mc_element(xmlDoc *doc, xmlNode *el, mc_state *st);

static void mc_children(xmlDoc *doc, xmlNode *parent, mc_state *st) {
  xmlNode *c = parent->children;
  while (c != NULL) {
    xmlNode *next = c->next;
    if (c->type == XML_ELEMENT_NODE) mc_element(doc, c, st);
    c = next;
  }
}

static void mc_element(xmlDoc *doc, xmlNode *el, mc_state *st) {
  size_t scope = st->n;
  /* Declared here, for this element and below: prefixes resolved where they are declared. */
  xmlChar *list = xmlGetNsProp(el, (const xmlChar *)"Ignorable", MC_NS);
  if (list != NULL) {
    char *save = NULL;
    for (char *tok = strtok_r((char *)list, " \t\r\n", &save); tok != NULL;
         tok = strtok_r(NULL, " \t\r\n", &save)) {
      xmlNs *ns = xmlSearchNs(doc, el, (const xmlChar *)tok);
      if (ns != NULL && ns->href != NULL)
        push((void ***)&st->ns, &st->n, &st->cap, (void *)ns->href);
    }
    xmlFree(list);
  }
  if (el->ns != NULL && xmlStrEqual(el->ns->href, MC_NS) &&
      xmlStrEqual(el->name, (const xmlChar *)"AlternateContent")) {
    xmlNode *fallback = NULL;
    for (xmlNode *c = el->children; c != NULL; c = c->next)
      if (c->type == XML_ELEMENT_NODE && c->ns != NULL && xmlStrEqual(c->ns->href, MC_NS) &&
          xmlStrEqual(c->name, (const xmlChar *)"Fallback"))
        fallback = c;
    if (fallback != NULL) {
      xmlNode *c = fallback->children;
      while (c != NULL) {
        xmlNode *next = c->next;
        xmlUnlinkNode(c);
        xmlNode *placed = xmlAddPrevSibling(el, c);
        if (placed != NULL && placed->type == XML_ELEMENT_NODE) mc_element(doc, placed, st);
        c = next;
      }
    }
    xmlUnlinkNode(el);
    if (push((void ***)&st->graves, &st->ngraves, &st->capgraves, el) != 0) xmlFreeNode(el);
    st->n = scope;
    return;
  }
  if (ignored(st, el->ns)) {
    xmlUnlinkNode(el);
    xmlFreeNode(el);
    st->n = scope;
    return;
  }
  xmlAttr *a = el->properties;
  while (a != NULL) {
    xmlAttr *next = a->next;
    if (ignored(st, a->ns)) xmlRemoveProp(a);
    a = next;
  }
  mc_children(doc, el, st);
  st->n = scope;
}

/* A parsed part: its tree after markup compatibility, and what that replaced. */
typedef struct {
  xmlDoc *doc;
  mc_state mc;
} part;

static void part_free(part *p) {
  for (size_t i = 0; i < p->mc.ngraves; i++) xmlFreeNode(p->mc.graves[i]);
  free(p->mc.graves);
  free(p->mc.ns);
  if (p->doc != NULL) xmlFreeDoc(p->doc);
}

/* No network, no external entities, no DTD loading; one-line parts may be long. */
#define PARSE_OPTIONS                                                                             \
  (XML_PARSE_NONET | XML_PARSE_NO_XXE | XML_PARSE_BIG_LINES | XML_PARSE_HUGE |                    \
   XML_PARSE_NO_SYS_CATALOG)

static void note_error(void *data, const xmlError *err) {
  if (err == NULL || err->level != XML_ERR_WARNING) *(int *)data = 1;
}

/* 1 when the part is valid as it stands, judged while it is parsed, without a tree; 0 when only
   lfm_xsd_validate can say: something is wrong with it, or it uses markup compatibility. */
int lfm_xsd_valid(void *schema, const unsigned char *bytes, size_t len) {
  if (memmem(bytes, len, MC_URI, sizeof MC_URI - 1) != NULL) return 0;
  int wrong = 0, valid = 0;
  xmlSchemaValidCtxt *v = xmlSchemaNewValidCtxt(schema);
  if (v == NULL) return 0;
  xmlSchemaSetValidStructuredErrors(v, note_error, &wrong);
  xmlSAXHandler *sax = NULL;
  void *user = NULL;
  xmlSchemaSAXPlugStruct *plug = xmlSchemaSAXPlug(v, &sax, &user);
  if (plug != NULL) {
    xmlParserCtxt *pc = xmlNewSAXParserCtxt(sax, user);
    if (pc != NULL) {
      xmlCtxtSetErrorHandler(pc, note_error, &wrong);
      xmlFreeDoc(xmlCtxtReadMemory(pc, (const char *)bytes, (int)len, "part.xml", "UTF-8", PARSE_OPTIONS));
      valid = pc->wellFormed && !wrong && xmlSchemaIsValid(v) == 1;
      xmlFreeParserCtxt(pc);
    }
    xmlSchemaSAXUnplug(plug);
  }
  xmlSchemaFreeValidCtxt(v);
  return valid;
}

/* Validates one part against `schema`, the root's namespace in `root_ns`. Returns 1 when it was
   validated (the problems went to the callback: a root the set declares nothing for is libxml2's
   cvc-elt.1), -1 when it is not well-formed XML (reported), -2 on internal failure. */
int lfm_xsd_validate(void *schema, const unsigned char *bytes, size_t len, lfm_xsd_report report,
                     void *ctx, char *root_ns, size_t root_ns_cap) {
  sink s = {report, ctx};
  if (root_ns_cap > 0) root_ns[0] = 0;
  xmlSAXHandler sax;
  memset(&sax, 0, sizeof sax);
  xmlSAXVersion(&sax, 2);
  sax.startElementNs = start_element;
  xmlParserCtxt *pc = xmlNewSAXParserCtxt(&sax, NULL);
  if (pc == NULL) return -2;
  xmlCtxtSetErrorHandler(pc, pass_on, &s);
  part p;
  memset(&p, 0, sizeof p);
  p.doc = xmlCtxtReadMemory(pc, (const char *)bytes, (int)len, "part.xml", "UTF-8", PARSE_OPTIONS);
  int wellformed = pc->wellFormed;
  xmlFreeParserCtxt(pc);
  if (p.doc == NULL || !wellformed) {
    part_free(&p);
    return -1;
  }
  xmlNode *root = xmlDocGetRootElement(p.doc);
  if (root == NULL) {
    part_free(&p);
    return -1;
  }
  mc_element(p.doc, root, &p.mc);
  root = xmlDocGetRootElement(p.doc);
  if (root != NULL && root->ns != NULL && root->ns->href != NULL && root_ns_cap > 0) {
    size_t n = strlen((const char *)root->ns->href);
    if (n >= root_ns_cap) n = root_ns_cap - 1;
    memcpy(root_ns, root->ns->href, n);
    root_ns[n] = 0;
  }
  xmlSchemaValidCtxt *v = xmlSchemaNewValidCtxt(schema);
  if (v == NULL) {
    part_free(&p);
    return -2;
  }
  xmlSchemaSetValidStructuredErrors(v, pass_on, &s);
  int r = xmlSchemaValidateDoc(v, p.doc);
  xmlSchemaFreeValidCtxt(v);
  part_free(&p);
  return r < 0 ? -2 : 1;
}
