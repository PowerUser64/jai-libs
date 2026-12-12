/* SQLite's amalgamation with the options of bindings/sqlite/tools/build_libs.jai, for BuildCpp. The vec1 extension, which the
   published archive has too, is left out: it takes files and flags of its own, and only `sqlite/vector` needs it. */
#define SQLITE_THREADSAFE 1
#define SQLITE_OMIT_LOAD_EXTENSION
#define SQLITE_ENABLE_FTS5
#define SQLITE_ENABLE_MATH_FUNCTIONS
#define SQLITE_DQS 0
#define SQLITE_DEFAULT_WAL_SYNCHRONOUS 1
#define SQLITE_ENABLE_API_ARMOR
#define HAVE_USLEEP 1
#define HAVE_LOCALTIME_R 1
#define HAVE_GMTIME_R 1
#define HAVE_FDATASYNC 1
#include "sqlite3.c"
