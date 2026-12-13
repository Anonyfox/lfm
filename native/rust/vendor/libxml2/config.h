/* libxml2's configuration for lfm, written by hand for the two platforms lfm builds on (macOS and
   Linux with glibc): what the configure scripts would find there. Only XML Schema validation is
   compiled (include/libxml/xmlversion.h): no HTTP, no catalogs, no iconv or ICU, no zlib or LZMA, no
   modules, no Python. Nothing reads /etc. */
#define HAVE_DECL_GETENTROPY 1
#define HAVE_DECL_GLOB 0
#define HAVE_DECL_MMAP 0
#define HAVE_FUNC_ATTRIBUTE_DESTRUCTOR 1
#define HAVE_STDINT_H 1
#define XML_SYSCONFDIR "/nonexistent"
#define XML_THREAD_LOCAL _Thread_local
