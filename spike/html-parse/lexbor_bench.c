// Spike: parse real pages with lexbor, time it, count nodes and parse errors with offsets.
#include <lexbor/html/html.h>
#include <lexbor/html/tokenizer.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
static double now_ms(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec*1e3+t.tv_nsec/1e6;}
static size_t count(lxb_dom_node_t *n){size_t c=1;for(lxb_dom_node_t*k=n->first_child;k;k=k->next)c+=count(k);return c;}
int main(int argc,char**argv){
  int reps=atoi(argv[1]);
  for(int a=2;a<argc;a++){
    FILE*f=fopen(argv[a],"rb");fseek(f,0,SEEK_END);long n=ftell(f);rewind(f);
    unsigned char*buf=malloc(n);fread(buf,1,n,f);fclose(f);
    double best=1e9;size_t nodes=0,errs=0;
    for(int r=0;r<reps;r++){
      double t=now_ms();
      lxb_html_document_t*doc=lxb_html_document_create();
      lxb_html_parser_t*p=doc->dom_document.parser;(void)p;
      lxb_html_document_parse(doc,buf,n);
      double e=now_ms()-t; if(e<best)best=e;
      if(r==0){nodes=count(lxb_dom_interface_node(doc));
        lxb_html_tokenizer_t*tk=doc->dom_document.parser?((lxb_html_parser_t*)doc->dom_document.parser)->tkz:NULL;
        if(tk&&tk->parse_errors) errs=lexbor_array_obj_length(tk->parse_errors);}
      lxb_html_document_destroy(doc);
    }
    printf("lexbor     %-60s %8ld B  best %6.3f ms  nodes %6zu  tokenizer errors %zu\n",argv[a],n,best,nodes,errs);
    free(buf);
  }
}
