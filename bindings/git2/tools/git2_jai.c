/*
 * Compiled into the git2 binding's archive by tools/build_libs.jai, next to libgit2. Fixed-argument wrappers for the
 * few calls the binding can't make directly: git_libgit2_opts is variadic, whose calling convention differs between
 * platforms (Apple's arm64 passes variadic arguments on the stack), and mbedTLS's PSA layer, which TLS 1.3 needs, is
 * started here, as its names are made private to the archive.
 *
 * MIT License, as the rest of this repository's own code.
 */
#include "git2.h"
#include "git2/sys/errors.h"
#include "git2_features.h"

#ifdef GIT_MBEDTLS
# include <psa/crypto.h>
#endif

#if defined(__GNUC__)
# define GIT2_JAI_EXPORT __attribute__((visibility("default")))
#else
# define GIT2_JAI_EXPORT
#endif

/* git_libgit2_init, then, where mbedTLS is the TLS library, psa_crypto_init, which mbedTLS 3.6 requires before a
 * TLS 1.3 handshake and which is safe to call again. Returns git_libgit2_init's count, or a negative error. */
GIT2_JAI_EXPORT int git2_jai_init(void)
{
	int count = git_libgit2_init();
	if (count < 0)
		return count;
#ifdef GIT_MBEDTLS
	if (psa_crypto_init() != PSA_SUCCESS) {
		git_error_set_str(GIT_ERROR_SSL, "mbedTLS's psa_crypto_init failed");
		return -1;
	}
#endif
	return count;
}

/* GIT_OPT_SET_SSL_CERT_LOCATIONS: a file of PEM certificates, a folder of them, or both. */
GIT2_JAI_EXPORT int git2_jai_set_ssl_cert_locations(const char *file, const char *path)
{
	return git_libgit2_opts(GIT_OPT_SET_SSL_CERT_LOCATIONS, file, path);
}

/* GIT_OPT_SET_SEARCH_PATH: where configuration files of one level are looked for. NULL restores the default. */
GIT2_JAI_EXPORT int git2_jai_set_search_path(int level, const char *path)
{
	return git_libgit2_opts(GIT_OPT_SET_SEARCH_PATH, (git_config_level_t)level, path);
}

/* GIT_OPT_GET_SEARCH_PATH, into a buffer the caller frees with git_buf_dispose. */
GIT2_JAI_EXPORT int git2_jai_get_search_path(int level, git_buf *out)
{
	return git_libgit2_opts(GIT_OPT_GET_SEARCH_PATH, (git_config_level_t)level, out);
}

/* GIT_OPT_SET_OWNER_VALIDATION: whether to refuse repositories owned by another user, as git does. */
GIT2_JAI_EXPORT int git2_jai_set_owner_validation(int enabled)
{
	return git_libgit2_opts(GIT_OPT_SET_OWNER_VALIDATION, enabled);
}

/* GIT_OPT_SET_SERVER_CONNECT_TIMEOUT and GIT_OPT_SET_SERVER_TIMEOUT, in milliseconds; 0 for none. */
GIT2_JAI_EXPORT int git2_jai_set_server_timeouts(int connect_ms, int io_ms)
{
	int error = git_libgit2_opts(GIT_OPT_SET_SERVER_CONNECT_TIMEOUT, connect_ms);
	if (error < 0)
		return error;
	return git_libgit2_opts(GIT_OPT_SET_SERVER_TIMEOUT, io_ms);
}
