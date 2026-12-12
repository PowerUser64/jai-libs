// What `#import "jai_libs_testing"` means under `jacket test`, which needs tests that take its own module's `Test`. A jacket.toml puts tests/jacket on its
// import path; build_new.jai never does, and finds build_new/testing/jai_libs_testing. It goes when `jacket test` is no longer used.
using Jackets_Own_Testing :: #import "Extensions/Testing";
