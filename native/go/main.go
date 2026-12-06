// Package main is lfm's Go c-archive: esbuild and net/http behind a C ABI (rewrite/design.md, section 10).
// Only one Go c-archive may live in a process, so every Go engine joins this one.
package main

import "C"

import "runtime"

//export lfm_go_version
func lfm_go_version() *C.char {
	return C.CString(runtime.Version())
}

func main() {}
