#ifndef XSH_RT_H
#define XSH_RT_H

#ifdef __linux__
#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif
#endif

#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <glob.h>
#include <libgen.h>
#include <limits.h>
#include <math.h>
#include <poll.h>
#include <pthread.h>
#include <pwd.h>
#include <setjmp.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

#ifdef __APPLE__
#include <mach-o/dyld.h>
#endif

#if XSH_HAS_EVAL_SERVER
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#endif

#if defined(__clang__) && defined(__has_attribute)
#if __has_attribute(musttail)
#define XSH_MUSTTAIL __attribute__((musttail))
#define XSH_HAS_MUSTTAIL 1
#endif
#endif
#ifndef XSH_MUSTTAIL
#define XSH_MUSTTAIL
#define XSH_HAS_MUSTTAIL 0
#endif

#if defined(__GNUC__) || defined(__clang__)
#define XSH_MALLOC __attribute__((malloc))
#else
#define XSH_MALLOC
#endif

#define XSH_MODE_CAPTURE 0
#define XSH_MODE_SCRIPT 1

typedef struct XCtx XCtx;
typedef struct XClosure XClosure;
typedef struct XError XError;

typedef struct {
    const char *file;
    int line;
    int col;
} XLoc;

typedef struct {
    const char *ptr;
    uint32_t len;
    uint8_t is_sym;
} XStr;

typedef struct {
    const int64_t *items;
    uint32_t len;
} XIntList;

typedef enum {
    XTAG_VOID = 0,
    XTAG_INT,
    XTAG_FLOAT,
    XTAG_SYM,
    XTAG_STR,
    XTAG_LIST,
    XTAG_INTLIST,
    XTAG_CLOSURE,
    XTAG_ERROR,
    XTAG_DICT
} XTag;

#define XVAL_FLAG_BARRIER 1

typedef struct XVal XVal;
struct XVal {
    uint8_t tag;
    uint8_t flags;
    uint16_t pad;
    uint32_t len;
    union {
        int64_t i;
        double d;
        const char *str;
        const XVal *list;
        const int64_t *ilist;
        XClosure *clos;
        XError *err;
    } as;
};

typedef struct {
    const XVal *items;
    uint32_t len;
} XList;

struct XError {
    const char *msg;
    XLoc loc;
};

typedef XVal (*XTrampFn)(XCtx * restrict ctx);
typedef XVal (*XClosureFn)(XCtx * restrict ctx, XClosure * restrict clos, uint8_t mode, int argc, const XVal * restrict argv);

struct XClosure {
    XClosureFn fn;
    int arity;
    uint8_t variadic;
    uint8_t bare_ellipsis;
    int n_caps;
    const char *param_desc;
    const XVal *caps;
};

/* =========================================================================
 * Bump-Pointer Arena Allocator
 * ========================================================================= */

#define XARENA_DEFAULT_CHUNK (256 * 1024)

typedef struct XArenaChunk {
    struct XArenaChunk *next;
    size_t cap;
    size_t used;
    uint8_t data[];
} XArenaChunk;

typedef struct {
    XArenaChunk *head;
    XArenaChunk *cur;
    size_t total_allocated;
} XArena;

typedef struct {
    XArenaChunk *chunk;
    size_t used;
    size_t total_allocated;
} XArenaMark;

XSH_MALLOC
static inline XArenaChunk *xarena_new_chunk(size_t min_sz) {
    size_t cap = XARENA_DEFAULT_CHUNK;
    if (min_sz > cap) cap = min_sz;
    XArenaChunk *c = (XArenaChunk *)malloc(sizeof(XArenaChunk) + cap);
    if (!c) {
        fprintf(stderr, "xsh fatal: out of memory allocating %zu bytes\n", cap);
        abort();
    }
    c->next = NULL;
    c->cap = cap;
    c->used = 0;
    return c;
}

static inline void xarena_init(XArena *a) {
    a->head = xarena_new_chunk(XARENA_DEFAULT_CHUNK);
    a->cur = a->head;
    a->total_allocated = a->head->cap;
}

static inline void xarena_destroy(XArena *a) {
    XArenaChunk *c = a->head;
    while (c) {
        XArenaChunk *nxt = c->next;
        free(c);
        c = nxt;
    }
    a->head = NULL;
    a->cur = NULL;
    a->total_allocated = 0;
}

static _Thread_local XArenaChunk *g_tl_chunk_pool = NULL;
static _Thread_local int g_tl_chunk_pool_n = 0;

static inline XArenaChunk *xarena_pop_chunk(size_t min_sz) {
    if (min_sz <= XARENA_DEFAULT_CHUNK && g_tl_chunk_pool) {
        XArenaChunk *c = g_tl_chunk_pool;
        g_tl_chunk_pool = c->next;
        g_tl_chunk_pool_n--;
        c->next = NULL;
        c->used = 0;
        return c;
    }
    return xarena_new_chunk(min_sz);
}

static inline void xarena_trash_arena(XArena * restrict a) {
    XArenaChunk *c = a->head;
    while (c) {
        XArenaChunk *nxt = c->next;
        if (c->cap == XARENA_DEFAULT_CHUNK && g_tl_chunk_pool_n < 16) {
            c->used = 0;
            c->next = g_tl_chunk_pool;
            g_tl_chunk_pool = c;
            g_tl_chunk_pool_n++;
        } else {
            free(c);
        }
        c = nxt;
    }
    a->head = NULL;
    a->cur = NULL;
    a->total_allocated = 0;
}

XSH_MALLOC
static inline void *xarena_alloc(XArena * restrict a, size_t sz) {
    if (sz == 0) sz = 1;
    size_t aligned = (sz + 7u) & ~(size_t)7u;
    if (a->cur && a->cur->used + aligned <= a->cur->cap) {
        void *p = a->cur->data + a->cur->used;
        a->cur->used += aligned;
        return p;
    }
    if (!a->head) {
        XArenaChunk *nc = xarena_pop_chunk(aligned);
        nc->used = aligned;
        a->head = nc;
        a->cur = nc;
        a->total_allocated = nc->cap;
        return nc->data;
    }
    XArenaChunk *nxt = a->cur->next;
    while (nxt && nxt->cap < aligned) {
        nxt = nxt->next;
    }
    if (nxt) {
        nxt->used = aligned;
        a->cur = nxt;
        return nxt->data;
    }
    XArenaChunk *nc = xarena_pop_chunk(aligned);
    nc->used = aligned;
    a->cur->next = nc;
    a->cur = nc;
    a->total_allocated += nc->cap;
    return nc->data;
}

static inline char *xarena_strdup(XArena * restrict a, const char * restrict s, size_t len) {
    char * restrict dst = (char *)xarena_alloc(a, len + 1);
    if (len > 0) memcpy(dst, s, len);
    dst[len] = '\0';
    return dst;
}

static inline XArenaMark xarena_mark(XArena *a) {
    XArenaMark m;
    m.chunk = a->cur;
    m.used = a->cur->used;
    m.total_allocated = a->total_allocated;
    return m;
}

static inline void xarena_rewind(XArena *a, XArenaMark m) {
    a->cur = m.chunk;
    a->cur->used = m.used;
    XArenaChunk *c = a->cur->next;
    while (c) {
        c->used = 0;
        c = c->next;
    }
}

/* =========================================================================
 * Runtime Context & Synchronization
 * ========================================================================= */

typedef struct {
    const char *name;
    XClosureFn fn;
    int arity;
    uint8_t variadic;
    uint8_t bare_ellipsis;
    const char *param_desc;
} XDynFuncEntry;

typedef struct {
    const char *name;
    int n_sig;
    const char **sig;
} XTypeSigEntry;

struct XCtx {
    XArena arena;
    jmp_buf *raise_jmp;
    const char *raise_msg;
    XLoc raise_loc;
    XError *pending_err;

    XVal targs[32];
    int targc;
    uint8_t tmode;
    XClosure *tclos;
    XTrampFn tnext;
};

static pthread_mutex_t g_env_mu = PTHREAD_MUTEX_INITIALIZER;
static int g_last_exit_code = 0;
static int g_want_trace = 0;
static int g_want_debug = 0;
static int g_want_inform = 0;
static int g_want_warn = 1;
static int g_want_errors = 1;
static int g_want_helpful = 1;

static char **g_dir_history = NULL;
static size_t g_dir_history_len = 0;
static size_t g_dir_history_cap = 0;

static XDynFuncEntry *g_dyn_funcs = NULL;
static size_t g_dyn_funcs_len = 0;
static size_t g_dyn_funcs_cap = 0;

static XTypeSigEntry *g_type_sigs = NULL;
static size_t g_type_sigs_len = 0;
static size_t g_type_sigs_cap = 0;

static inline void xsh_ctx_init(XCtx *ctx) {
    memset(ctx, 0, sizeof(*ctx));
    xarena_init(&ctx->arena);
}

static inline void xsh_ctx_destroy(XCtx *ctx) {
    xarena_destroy(&ctx->arena);
}

static inline void xsh_set_last_exit_code(int code) {
    pthread_mutex_lock(&g_env_mu);
    g_last_exit_code = code;
    pthread_mutex_unlock(&g_env_mu);
}

static inline int xsh_get_last_exit_code(void) {
    pthread_mutex_lock(&g_env_mu);
    int c = g_last_exit_code;
    pthread_mutex_unlock(&g_env_mu);
    return c;
}

static inline void xsh_record_dir(const char *dir) {
    if (!dir) return;
    pthread_mutex_lock(&g_env_mu);
    if (g_dir_history_len == 0 || strcmp(g_dir_history[g_dir_history_len - 1], dir) != 0) {
        if (g_dir_history_len == g_dir_history_cap) {
            g_dir_history_cap = g_dir_history_cap ? g_dir_history_cap * 2 : 16;
            g_dir_history = (char **)realloc(g_dir_history, g_dir_history_cap * sizeof(char *));
        }
        g_dir_history[g_dir_history_len++] = strdup(dir);
    }
    pthread_mutex_unlock(&g_env_mu);
}

static inline void xsh_register_dyn_func(const char *name, XClosureFn fn, int arity, uint8_t variadic, uint8_t bare_ellipsis, const char *pdesc) {
    pthread_mutex_lock(&g_env_mu);
    for (size_t i = 0; i < g_dyn_funcs_len; i++) {
        if (strcmp(g_dyn_funcs[i].name, name) == 0) {
            g_dyn_funcs[i].fn = fn;
            g_dyn_funcs[i].arity = arity;
            g_dyn_funcs[i].variadic = variadic;
            g_dyn_funcs[i].bare_ellipsis = bare_ellipsis;
            g_dyn_funcs[i].param_desc = pdesc;
            pthread_mutex_unlock(&g_env_mu);
            return;
        }
    }
    if (g_dyn_funcs_len == g_dyn_funcs_cap) {
        g_dyn_funcs_cap = g_dyn_funcs_cap ? g_dyn_funcs_cap * 2 : 32;
        g_dyn_funcs = (XDynFuncEntry *)realloc(g_dyn_funcs, g_dyn_funcs_cap * sizeof(XDynFuncEntry));
    }
    XDynFuncEntry e;
    e.name = strdup(name);
    e.fn = fn;
    e.arity = arity;
    e.variadic = variadic;
    e.bare_ellipsis = bare_ellipsis;
    e.param_desc = pdesc ? strdup(pdesc) : "";
    g_dyn_funcs[g_dyn_funcs_len++] = e;
    pthread_mutex_unlock(&g_env_mu);
}

static inline bool xsh_lookup_dyn_func(const char *name, XDynFuncEntry *out) {
    pthread_mutex_lock(&g_env_mu);
    for (size_t i = 0; i < g_dyn_funcs_len; i++) {
        if (strcmp(g_dyn_funcs[i].name, name) == 0) {
            *out = g_dyn_funcs[i];
            pthread_mutex_unlock(&g_env_mu);
            return true;
        }
    }
    pthread_mutex_unlock(&g_env_mu);
    return false;
}

static inline void xsh_set_type_sig(const char *name, int n_sig, const char **sig) {
    pthread_mutex_lock(&g_env_mu);
    char **copy = (char **)malloc((size_t)n_sig * sizeof(char *));
    for (int i = 0; i < n_sig; i++) copy[i] = strdup(sig[i]);
    for (size_t i = 0; i < g_type_sigs_len; i++) {
        if (strcmp(g_type_sigs[i].name, name) == 0) {
            g_type_sigs[i].n_sig = n_sig;
            g_type_sigs[i].sig = (const char **)copy;
            pthread_mutex_unlock(&g_env_mu);
            return;
        }
    }
    if (g_type_sigs_len == g_type_sigs_cap) {
        g_type_sigs_cap = g_type_sigs_cap ? g_type_sigs_cap * 2 : 32;
        g_type_sigs = (XTypeSigEntry *)realloc(g_type_sigs, g_type_sigs_cap * sizeof(XTypeSigEntry));
    }
    XTypeSigEntry e;
    e.name = strdup(name);
    e.n_sig = n_sig;
    e.sig = (const char **)copy;
    g_type_sigs[g_type_sigs_len++] = e;
    pthread_mutex_unlock(&g_env_mu);
}

/* =========================================================================
 * Value Constructors, Errors & Arena Compaction
 * ========================================================================= */

static inline XVal xval_void(void) {
    XVal v;
    v.tag = XTAG_VOID;
    v.flags = 0;
    v.pad = 0;
    v.len = 0;
    v.as.i = 0;
    return v;
}

static inline XVal xval_int(int64_t i) {
    XVal v;
    v.tag = XTAG_INT;
    v.flags = 0;
    v.pad = 0;
    v.len = 0;
    v.as.i = i;
    return v;
}

static inline XVal xval_float(double d) {
    XVal v;
    v.tag = XTAG_FLOAT;
    v.flags = 0;
    v.pad = 0;
    v.len = 0;
    v.as.d = d;
    return v;
}

static inline XVal xval_sym_static(const char *s, uint32_t len) {
    XVal v;
    v.tag = XTAG_SYM;
    v.flags = 0;
    v.pad = 0;
    v.len = len;
    v.as.str = s;
    return v;
}

static inline XVal xval_str_static(const char *s, uint32_t len) {
    XVal v;
    v.tag = XTAG_STR;
    v.flags = 0;
    v.pad = 0;
    v.len = len;
    v.as.str = s;
    return v;
}

static inline XVal xval_str_arena(XCtx *ctx, const char *s, size_t len) {
    char *p = xarena_strdup(&ctx->arena, s, len);
    XVal v;
    v.tag = XTAG_STR;
    v.flags = 0;
    v.pad = 0;
    v.len = (uint32_t)len;
    v.as.str = p;
    return v;
}

static inline XVal xval_sym_arena(XCtx *ctx, const char *s, size_t len) {
    char *p = xarena_strdup(&ctx->arena, s, len);
    XVal v;
    v.tag = XTAG_SYM;
    v.flags = 0;
    v.pad = 0;
    v.len = (uint32_t)len;
    v.as.str = p;
    return v;
}

static inline XVal xval_intstr_arena(XCtx *ctx, int64_t n) {
    char buf[32];
    int l = snprintf(buf, sizeof(buf), "%lld", (long long)n);
    return xval_str_arena(ctx, buf, (size_t)l);
}

static inline XVal xval_from_xstr(XStr s) {
    XVal v;
    v.tag = s.is_sym ? XTAG_SYM : XTAG_STR;
    v.flags = 0;
    v.pad = 0;
    v.len = s.len;
    v.as.str = s.ptr ? s.ptr : "";
    return v;
}

static inline XVal xval_from_xintlist(XIntList il) {
    XVal v;
    v.tag = XTAG_INTLIST;
    v.flags = 0;
    v.pad = 0;
    v.len = il.len;
    v.as.ilist = il.items;
    return v;
}

static inline XVal xval_from_xlist(XList l) {
    XVal v;
    v.tag = XTAG_LIST;
    v.flags = 0;
    v.pad = 0;
    v.len = l.len;
    v.as.list = l.items;
    return v;
}

/* A dict holds len key/value pairs as 2*len XVals (k0 v0 k1 v1 ...), sorted by key bytes. */
static inline XVal xval_from_dict(const XVal *pairs, uint32_t len) {
    XVal v;
    v.tag = XTAG_DICT;
    v.flags = 0;
    v.pad = 0;
    v.len = len;
    v.as.list = pairs;
    return v;
}

static inline XVal xval_from_closure(XClosure *c) {
    XVal v;
    v.tag = XTAG_CLOSURE;
    v.flags = 0;
    v.pad = 0;
    v.len = 0;
    v.as.clos = c;
    return v;
}

static inline XVal xval_error(XCtx *ctx, XLoc loc, const char *fmt, ...) {
    char buf[1024];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    XError *err = (XError *)xarena_alloc(&ctx->arena, sizeof(XError));
    err->msg = xarena_strdup(&ctx->arena, buf, strlen(buf));
    err->loc = loc;
    XVal v;
    v.tag = XTAG_ERROR;
    v.flags = 0;
    v.pad = 0;
    v.len = 0;
    v.as.err = err;
    return v;
}

static inline XVal xsh_set_pending_err(XCtx *ctx, XVal err_val) {
    if (err_val.tag == XTAG_ERROR) {
        ctx->pending_err = err_val.as.err;
    }
    return err_val;
}

#if defined(__GNUC__) || defined(__clang__)
__attribute__((noreturn))
#endif
static inline void xsh_raise(XCtx *ctx, XLoc loc, const char *fmt, ...) {
    char buf[1024];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    if (ctx->raise_jmp) {
        ctx->raise_msg = xarena_strdup(&ctx->arena, buf, strlen(buf));
        ctx->raise_loc = loc;
        longjmp(*ctx->raise_jmp, 1);
    }
    if (loc.file && loc.file[0]) {
        fprintf(stderr, "%s:%d:%d: %s\n", loc.file, loc.line, loc.col, buf);
    } else {
        fprintf(stderr, "%s\n", buf);
    }
    exit(1);
}

static inline const char *xsh_typeof_cstr(XVal v) {
    switch (v.tag) {
    case XTAG_INT:
    case XTAG_SYM:
        return "symbol";
    case XTAG_FLOAT:
    case XTAG_STR:
        return "string";
    case XTAG_LIST:
    case XTAG_INTLIST:
        return "list";
    case XTAG_CLOSURE:
        return "lambda";
    case XTAG_VOID:
        return "void";
    case XTAG_ERROR:
        return "error";
    case XTAG_DICT:
        return "dict";
    }
    return "symbol";
}

/* =========================================================================
 * Strict String / Number / Tree Conversions
 * ========================================================================= */

static inline XStr xsh_val_to_xstr(XCtx *ctx, XVal v) {
    switch (v.tag) {
    case XTAG_SYM:
        return (XStr){v.as.str ? v.as.str : "", v.len, 1};
    case XTAG_STR:
        return (XStr){v.as.str ? v.as.str : "", v.len, 0};
    case XTAG_INT: {
        char buf[32];
        int l = snprintf(buf, sizeof(buf), "%lld", (long long)v.as.i);
        char *p = xarena_strdup(&ctx->arena, buf, (size_t)l);
        return (XStr){p, (uint32_t)l, 1};
    }
    case XTAG_FLOAT: {
        char buf[64];
        double d = v.as.d;
        if (d == 0.0) d = 0.0;
        int l = snprintf(buf, sizeof(buf), "%.15g", d);
        char *p = xarena_strdup(&ctx->arena, buf, (size_t)l);
        return (XStr){p, (uint32_t)l, 0};
    }
    case XTAG_VOID:
        return (XStr){"void", 4, 0};
    case XTAG_ERROR:
        if (v.as.err && v.as.err->msg) {
            return (XStr){v.as.err->msg, (uint32_t)strlen(v.as.err->msg), 0};
        }
        return (XStr){"", 0, 0};
    case XTAG_INTLIST: {
        size_t cap = 16 + (size_t)v.len * 8;
        char *buf = (char *)malloc(cap);
        size_t pos = 0;
        buf[pos++] = '{';
        for (uint32_t i = 0; i < v.len; i++) {
            char nb[32];
            int nl = snprintf(nb, sizeof(nb), "%lld", (long long)v.as.ilist[i]);
            size_t need = pos + (size_t)nl + 4;
            if (need > cap) {
                cap = need * 2;
                buf = (char *)realloc(buf, cap);
            }
            if (i > 0) buf[pos++] = ' ';
            memcpy(buf + pos, nb, (size_t)nl);
            pos += (size_t)nl;
        }
        buf[pos++] = '}';
        char *out = xarena_strdup(&ctx->arena, buf, pos);
        free(buf);
        return (XStr){out, (uint32_t)pos, 0};
    }
    case XTAG_LIST: {
        size_t cap = 32;
        char *buf = (char *)malloc(cap);
        size_t pos = 0;
        buf[pos++] = '{';
        for (uint32_t i = 0; i < v.len; i++) {
            XStr es = xsh_val_to_xstr(ctx, v.as.list[i]);
            size_t need = pos + es.len + 4;
            if (need > cap) {
                cap = need * 2;
                buf = (char *)realloc(buf, cap);
            }
            if (i > 0) buf[pos++] = ' ';
            if (es.len > 0) {
                memcpy(buf + pos, es.ptr, es.len);
                pos += es.len;
            }
        }
        buf[pos++] = '}';
        char *out = xarena_strdup(&ctx->arena, buf, pos);
        free(buf);
        return (XStr){out, (uint32_t)pos, 0};
    }
    case XTAG_DICT: {
        size_t cap = 32;
        char *buf = (char *)malloc(cap);
        size_t pos = 0;
        memcpy(buf, "{dict", 5);
        pos = 5;
        for (uint32_t i = 0; i < 2 * v.len; i++) {
            XStr es = xsh_val_to_xstr(ctx, v.as.list[i]);
            size_t need = pos + es.len + 4;
            if (need > cap) {
                cap = need * 2;
                buf = (char *)realloc(buf, cap);
            }
            buf[pos++] = ' ';
            if (es.len > 0) {
                memcpy(buf + pos, es.ptr, es.len);
                pos += es.len;
            }
        }
        buf[pos++] = '}';
        char *out = xarena_strdup(&ctx->arena, buf, pos);
        free(buf);
        return (XStr){out, (uint32_t)pos, 0};
    }
    case XTAG_CLOSURE: {
        const char *pdesc = (v.as.clos && v.as.clos->param_desc) ? v.as.clos->param_desc : "";
        size_t pl = strlen(pdesc);
        size_t tot = pl + 6;
        char *out = (char *)xarena_alloc(&ctx->arena, tot + 1);
        snprintf(out, tot + 1, "{%s | ...}", pdesc);
        return (XStr){out, (uint32_t)strlen(out), 0};
    }
    }
    return (XStr){"", 0, 0};
}

static inline XStr xsh_xintlist_to_xstr(XCtx *ctx, XIntList il) {
    return xsh_val_to_xstr(ctx, xval_from_xintlist(il));
}

static inline XStr xsh_xlist_to_xstr(XCtx *ctx, XList l) {
    return xsh_val_to_xstr(ctx, xval_from_xlist(l));
}

static inline XStr xsh_int_to_xstr(XCtx *ctx, int64_t n, uint8_t is_sym) {
    char buf[32];
    int l = snprintf(buf, sizeof(buf), "%lld", (long long)n);
    char *p = xarena_strdup(&ctx->arena, buf, (size_t)l);
    return (XStr){p, (uint32_t)l, is_sym};
}

static inline XStr xsh_float_to_xstr(XCtx *ctx, double d) {
    char buf[64];
    if (d == 0.0) d = 0.0;
    int l = snprintf(buf, sizeof(buf), "%.15g", d);
    char *p = xarena_strdup(&ctx->arena, buf, (size_t)l);
    return (XStr){p, (uint32_t)l, 0};
}

static inline int64_t xsh_cstr_to_int64(XCtx *ctx, const char *s, size_t len, XLoc loc, const char *op) {
    if (len == 0) {
        xsh_raise(ctx, loc, "%s: '' is not an integer", op);
    }
    char *tmp = (char *)malloc(len + 1);
    memcpy(tmp, s, len);
    tmp[len] = '\0';

    /* Reject leading/trailing whitespace just like Go strconv.Atoi */
    size_t idx = 0;
    if (tmp[idx] == '+' || tmp[idx] == '-') idx++;
    bool has_digits = (idx < len);
    for (size_t k = idx; k < len; k++) {
        if (tmp[k] < '0' || tmp[k] > '9') {
            has_digits = false;
            break;
        }
    }
    if (has_digits) {
        errno = 0;
        char *endp = NULL;
        long long val = strtoll(tmp, &endp, 10);
        if (errno == ERANGE) {
            free(tmp);
            xsh_raise(ctx, loc, "%s: integer '%.*s' is out of range", op, (int)len, s);
        }
        if (endp == tmp + len) {
            free(tmp);
            return (int64_t)val;
        }
    }
    /* Check if it's a valid finite float for the helpful diagnostic */
    if (!isspace((unsigned char)tmp[0])) {
        errno = 0;
        char *endp = NULL;
        double dv = strtod(tmp, &endp);
        if (endp == tmp + len && errno != ERANGE && isfinite(dv)) {
            free(tmp);
            xsh_raise(ctx, loc, "%s: '%.*s' is a float — integer ops are + - * / gt lt; float ops are +. -. *. /. gt. lt.", op, (int)len, s);
        }
    }
    free(tmp);
    xsh_raise(ctx, loc, "%s: '%.*s' is not an integer", op, (int)len, s);
}

static inline int64_t xsh_xstr_to_int64(XCtx *ctx, XStr s, XLoc loc, const char *op) {
    return xsh_cstr_to_int64(ctx, s.ptr ? s.ptr : "", s.len, loc, op);
}

static inline int64_t xsh_val_to_int64(XCtx *ctx, XVal v, XLoc loc, const char *op) {
    if (v.tag == XTAG_INT) return v.as.i;
    if (v.tag == XTAG_FLOAT) {
        XStr fs = xsh_float_to_xstr(ctx, v.as.d);
        return xsh_cstr_to_int64(ctx, fs.ptr, fs.len, loc, op);
    }
    if (v.tag == XTAG_SYM || v.tag == XTAG_STR) {
        return xsh_cstr_to_int64(ctx, v.as.str ? v.as.str : "", v.len, loc, op);
    }
    XStr xs = xsh_val_to_xstr(ctx, v);
    return xsh_cstr_to_int64(ctx, xs.ptr, xs.len, loc, op);
}

static inline double xsh_cstr_to_double(XCtx *ctx, const char *s, size_t len, XLoc loc, const char *op) {
    if (len == 0 || isspace((unsigned char)s[0])) {
        xsh_raise(ctx, loc, "%s: '%.*s' is not a number", op, (int)len, s);
    }
    char *tmp = (char *)malloc(len + 1);
    memcpy(tmp, s, len);
    tmp[len] = '\0';
    errno = 0;
    char *endp = NULL;
    double dv = strtod(tmp, &endp);
    if (errno == ERANGE) {
        free(tmp);
        xsh_raise(ctx, loc, "%s: number '%.*s' is out of range", op, (int)len, s);
    }
    if (endp != tmp + len || !isfinite(dv)) {
        free(tmp);
        xsh_raise(ctx, loc, "%s: '%.*s' is not a number", op, (int)len, s);
    }
    free(tmp);
    return dv;
}

static inline double xsh_xstr_to_double(XCtx *ctx, XStr s, XLoc loc, const char *op) {
    return xsh_cstr_to_double(ctx, s.ptr ? s.ptr : "", s.len, loc, op);
}

static inline double xsh_val_to_double(XCtx *ctx, XVal v, XLoc loc, const char *op) {
    if (v.tag == XTAG_FLOAT) return v.as.d;
    if (v.tag == XTAG_INT) return (double)v.as.i;
    if (v.tag == XTAG_SYM || v.tag == XTAG_STR) {
        return xsh_cstr_to_double(ctx, v.as.str ? v.as.str : "", v.len, loc, op);
    }
    XStr xs = xsh_val_to_xstr(ctx, v);
    return xsh_cstr_to_double(ctx, xs.ptr, xs.len, loc, op);
}

static inline XList xsh_val_to_xlist(XCtx *ctx, XVal v, XLoc loc, const char *op) {
    if (v.tag == XTAG_LIST) return (XList){(XVal *)v.as.list, v.len};
    if (v.tag == XTAG_INTLIST) {
        XVal *items = (XVal *)xarena_alloc(&ctx->arena, (size_t)v.len * sizeof(XVal));
        for (uint32_t i = 0; i < v.len; i++) {
            items[i] = xval_int(v.as.ilist[i]);
        }
        return (XList){items, v.len};
    }
    xsh_raise(ctx, loc, "%s: expected a list, got %s", op, xsh_typeof_cstr(v));
}

static inline XVal xarena_deep_copy_val(XArena *dst, XVal v) {
    switch (v.tag) {
    case XTAG_VOID:
    case XTAG_INT:
    case XTAG_FLOAT:
        return v;
    case XTAG_SYM: {
        char *p = xarena_strdup(dst, v.as.str ? v.as.str : "", v.len);
        XVal r = v;
        r.as.str = p;
        return r;
    }
    case XTAG_STR: {
        char *p = xarena_strdup(dst, v.as.str ? v.as.str : "", v.len);
        XVal r = v;
        r.as.str = p;
        return r;
    }
    case XTAG_INTLIST: {
        int64_t *items = (int64_t *)xarena_alloc(dst, (size_t)v.len * sizeof(int64_t));
        if (v.len > 0) memcpy(items, v.as.ilist, (size_t)v.len * sizeof(int64_t));
        XVal r = v;
        r.as.ilist = items;
        return r;
    }
    case XTAG_LIST: {
        XVal * restrict items = (XVal *)xarena_alloc(dst, (size_t)v.len * sizeof(XVal));
        for (uint32_t i = 0; i < v.len; i++) {
            items[i] = xarena_deep_copy_val(dst, v.as.list[i]);
        }
        XVal r = v;
        r.as.list = items;
        return r;
    }
    case XTAG_DICT: {
        XVal * restrict items = (XVal *)xarena_alloc(dst, (size_t)(2 * v.len) * sizeof(XVal));
        for (uint32_t i = 0; i < 2 * v.len; i++) {
            items[i] = xarena_deep_copy_val(dst, v.as.list[i]);
        }
        XVal r = v;
        r.as.list = items;
        return r;
    }
    case XTAG_CLOSURE: {
        if (!v.as.clos) return v;
        XClosure * restrict nc = (XClosure *)xarena_alloc(dst, sizeof(XClosure));
        *nc = *v.as.clos;
        if (nc->n_caps > 0) {
            XVal * restrict ncaps = (XVal *)xarena_alloc(dst, (size_t)nc->n_caps * sizeof(XVal));
            for (int i = 0; i < nc->n_caps; i++) {
                ncaps[i] = xarena_deep_copy_val(dst, v.as.clos->caps[i]);
            }
            nc->caps = ncaps;
        }
        XVal r = v;
        r.as.clos = nc;
        return r;
    }
    case XTAG_ERROR: {
        if (!v.as.err) return v;
        XError *ne = (XError *)xarena_alloc(dst, sizeof(XError));
        *ne = *v.as.err;
        if (ne->msg) ne->msg = xarena_strdup(dst, ne->msg, strlen(ne->msg));
        XVal r = v;
        r.as.err = ne;
        return r;
    }
    }
    return v;
}

static inline bool xarena_ptr_in_arena(const XArena *a, const void *p) {
    if (!p || !a->head) return false;
    const uint8_t *bp = (const uint8_t *)p;
    for (const XArenaChunk *c = a->head; c; c = c->next) {
        if (bp >= c->data && bp < c->data + c->used) return true;
        if (c == a->cur) break;
    }
    return false;
}

static inline void xarena_step_loop(XCtx * restrict ctx, XVal * restrict live, int n_live) {
    XArena next = {0};
    for (int i = 0; i < n_live; i++) {
        XVal v = live[i];
        if (v.tag == XTAG_VOID || v.tag == XTAG_INT || v.tag == XTAG_FLOAT) continue;
        if ((v.tag == XTAG_STR || v.tag == XTAG_SYM) && !xarena_ptr_in_arena(&ctx->arena, v.as.str)) continue;
        if (v.tag == XTAG_INTLIST && !xarena_ptr_in_arena(&ctx->arena, v.as.ilist)) continue;
        live[i] = xarena_deep_copy_val(&next, v);
    }
    xarena_trash_arena(&ctx->arena);
    ctx->arena = next;
}

static inline void xarena_finish_err(XCtx * restrict ctx, XArena * restrict caller) {
    if (ctx->pending_err && xarena_ptr_in_arena(&ctx->arena, ctx->pending_err)) {
        XError *ne = (XError *)xarena_alloc(caller, sizeof(XError));
        *ne = *ctx->pending_err;
        if (ne->msg) ne->msg = xarena_strdup(caller, ne->msg, strlen(ne->msg));
        ctx->pending_err = ne;
    }
    xarena_trash_arena(&ctx->arena);
    ctx->arena = *caller;
}

static inline void xarena_finish_void(XCtx * restrict ctx, XArena * restrict caller) {
    if (ctx->arena.head) xarena_trash_arena(&ctx->arena);
    ctx->arena = *caller;
}

static inline XStr xarena_finish_str(XCtx * restrict ctx, XArena * restrict caller, XStr s) {
    if (!ctx->arena.head) {
        ctx->arena = *caller;
        return s;
    }
    if (s.ptr && s.len > 0 && xarena_ptr_in_arena(&ctx->arena, s.ptr)) {
        s.ptr = xarena_strdup(caller, s.ptr, s.len);
    }
    xarena_trash_arena(&ctx->arena);
    ctx->arena = *caller;
    return s;
}

static inline XIntList xarena_finish_intlist(XCtx * restrict ctx, XArena * restrict caller, XIntList il) {
    if (!ctx->arena.head) {
        ctx->arena = *caller;
        return il;
    }
    if (il.items && il.len > 0 && xarena_ptr_in_arena(&ctx->arena, il.items)) {
        size_t bytes = (size_t)il.len * sizeof(int64_t);
        int64_t * restrict dst = (int64_t *)xarena_alloc(caller, bytes);
        memcpy(dst, il.items, bytes);
        il.items = dst;
    }
    xarena_trash_arena(&ctx->arena);
    ctx->arena = *caller;
    return il;
}

static inline XVal xarena_finish_val(XCtx * restrict ctx, XArena * restrict caller, XVal v) {
    if (!ctx->arena.head) {
        ctx->arena = *caller;
        return v;
    }
    if (v.tag == XTAG_VOID || v.tag == XTAG_INT || v.tag == XTAG_FLOAT) {
        xarena_trash_arena(&ctx->arena);
        ctx->arena = *caller;
        return v;
    }
    if ((v.tag == XTAG_STR || v.tag == XTAG_SYM) &&
        (!v.as.str || v.len == 0 || !xarena_ptr_in_arena(&ctx->arena, v.as.str))) {
        xarena_trash_arena(&ctx->arena);
        ctx->arena = *caller;
        return v;
    }
    if (v.tag == XTAG_INTLIST &&
        (!v.as.ilist || v.len == 0 || !xarena_ptr_in_arena(&ctx->arena, v.as.ilist))) {
        xarena_trash_arena(&ctx->arena);
        ctx->arena = *caller;
        return v;
    }
    XVal out = xarena_deep_copy_val(caller, v);
    xarena_trash_arena(&ctx->arena);
    ctx->arena = *caller;
    return out;
}

static inline XList xarena_finish_list(XCtx * restrict ctx, XArena * restrict caller, XList l) {
    if (!ctx->arena.head) {
        ctx->arena = *caller;
        return l;
    }
    if (!l.items || l.len == 0) {
        xarena_trash_arena(&ctx->arena);
        ctx->arena = *caller;
        return l;
    }
    XVal out = xarena_deep_copy_val(caller, xval_from_xlist(l));
    xarena_trash_arena(&ctx->arena);
    ctx->arena = *caller;
    return (XList){out.as.list, out.len};
}

static inline XClosure *xarena_finish_clos(XCtx * restrict ctx, XArena * restrict caller, XClosure *c) {
    if (!ctx->arena.head) {
        ctx->arena = *caller;
        return c;
    }
    if (!c) {
        xarena_trash_arena(&ctx->arena);
        ctx->arena = *caller;
        return c;
    }
    XVal out = xarena_deep_copy_val(caller, xval_from_closure(c));
    xarena_trash_arena(&ctx->arena);
    ctx->arena = *caller;
    return out.as.clos;
}

/* =========================================================================
 * Builtin Helpers: Arithmetic, Equality, Strings, Lists, Filesystem
 * ========================================================================= */

static inline bool xsh_vals_equal(XCtx *ctx, XVal a, XVal b) {
    if (a.tag == XTAG_DICT || b.tag == XTAG_DICT) {
        if (a.tag != b.tag || a.len != b.len) return false;
        for (uint32_t i = 0; i < 2 * a.len; i++) {
            if (!xsh_vals_equal(ctx, a.as.list[i], b.as.list[i])) return false;
        }
        return true;
    }
    bool al = (a.tag == XTAG_LIST || a.tag == XTAG_INTLIST);
    bool bl = (b.tag == XTAG_LIST || b.tag == XTAG_INTLIST);
    if (al != bl) return false;
    if (!al) {
        if (a.tag == XTAG_INT && b.tag == XTAG_INT) return a.as.i == b.as.i;
        if (a.tag == XTAG_VOID || b.tag == XTAG_VOID) return a.tag == b.tag;
        XStr sa = xsh_val_to_xstr(ctx, a);
        XStr sb = xsh_val_to_xstr(ctx, b);
        if (sa.len != sb.len) return false;
        return memcmp(sa.ptr, sb.ptr, sa.len) == 0;
    }
    if (a.len != b.len) return false;
    if (a.tag == XTAG_INTLIST && b.tag == XTAG_INTLIST) {
        return memcmp(a.as.ilist, b.as.ilist, (size_t)a.len * sizeof(int64_t)) == 0;
    }
    for (uint32_t i = 0; i < a.len; i++) {
        XVal ea = (a.tag == XTAG_INTLIST) ? xval_int(a.as.ilist[i]) : a.as.list[i];
        XVal eb = (b.tag == XTAG_INTLIST) ? xval_int(b.as.ilist[i]) : b.as.list[i];
        if (!xsh_vals_equal(ctx, ea, eb)) return false;
    }
    return true;
}

static inline int64_t xsh_utf8_rune_count(const char *s, size_t len) {
    int64_t count = 0;
    for (size_t i = 0; i < len; i++) {
        if (((unsigned char)s[i] & 0xC0u) != 0x80u) count++;
    }
    return count;
}

static inline int64_t xsh_length(XCtx *ctx, XVal v, XLoc loc) {
    switch (v.tag) {
    case XTAG_LIST:
    case XTAG_INTLIST:
    case XTAG_DICT:
        return (int64_t)v.len;
    case XTAG_STR:
    case XTAG_SYM:
        return xsh_utf8_rune_count(v.as.str ? v.as.str : "", v.len);
    case XTAG_INT:
    case XTAG_FLOAT: {
        XStr s = xsh_val_to_xstr(ctx, v);
        return xsh_utf8_rune_count(s.ptr, s.len);
    }
    default:
        xsh_raise(ctx, loc, "length: expected a list, dict or string, got %s", xsh_typeof_cstr(v));
    }
}

static inline int64_t xsh_empty(XCtx *ctx, XVal v, XLoc loc) {
    switch (v.tag) {
    case XTAG_LIST:
    case XTAG_INTLIST:
    case XTAG_DICT:
        return v.len == 0 ? 1 : 0;
    case XTAG_STR:
    case XTAG_SYM:
        return v.len == 0 ? 1 : 0;
    case XTAG_INT:
    case XTAG_FLOAT:
        return 0;
    default:
        xsh_raise(ctx, loc, "empty?: expected a list, dict or string, got %s", xsh_typeof_cstr(v));
    }
}

static inline XVal xsh_cons(XCtx *ctx, XVal elem, XVal list, XLoc loc) {
    if (list.tag == XTAG_INTLIST && elem.tag == XTAG_INT) {
        uint32_t n = list.len + 1;
        int64_t * restrict items = (int64_t *)xarena_alloc(&ctx->arena, (size_t)n * sizeof(int64_t));
        items[0] = elem.as.i;
        if (list.len > 0) memcpy(items + 1, list.as.ilist, (size_t)list.len * sizeof(int64_t));
        return xval_from_xintlist((XIntList){items, n});
    }
    if (list.tag != XTAG_LIST && list.tag != XTAG_INTLIST) {
        xsh_raise(ctx, loc, "cons: second argument must be a list, got %s", xsh_typeof_cstr(list));
    }
    XList xl = xsh_val_to_xlist(ctx, list, loc, "cons");
    uint32_t n = xl.len + 1;
    XVal * restrict items = (XVal *)xarena_alloc(&ctx->arena, (size_t)n * sizeof(XVal));
    items[0] = elem;
    if (xl.len > 0) memcpy(items + 1, xl.items, (size_t)xl.len * sizeof(XVal));
    return xval_from_xlist((XList){items, n});
}

static inline XVal xsh_lindex(XCtx * restrict ctx, XVal list, XVal idx_val, XLoc loc) {
    if (list.tag != XTAG_LIST && list.tag != XTAG_INTLIST) {
        xsh_raise(ctx, loc, "lindex: expected a list, got %s", xsh_typeof_cstr(list));
    }
    int64_t idx = xsh_val_to_int64(ctx, idx_val, loc, "lindex index");
    if (idx < 0 || (uint64_t)idx >= (uint64_t)list.len) {
        xsh_raise(ctx, loc, "lindex: index %lld out of range for list of length %u", (long long)idx, list.len);
    }
    if (list.tag == XTAG_INTLIST) return xval_int(list.as.ilist[idx]);
    return list.as.list[idx];
}

static inline XVal xsh_lset(XCtx * restrict ctx, XVal list, XVal idx_val, XVal data, XLoc loc) {
    if (list.tag != XTAG_LIST && list.tag != XTAG_INTLIST) {
        xsh_raise(ctx, loc, "lset: expected a list, got %s", xsh_typeof_cstr(list));
    }
    int64_t pos = xsh_val_to_int64(ctx, idx_val, loc, "lset index");
    if (pos < 0 || (uint64_t)pos >= (uint64_t)list.len) {
        xsh_raise(ctx, loc, "lset: index %lld out of range for list of length %u", (long long)pos, list.len);
    }
    XList xl = xsh_val_to_xlist(ctx, list, loc, "lset");
    XVal * restrict items = (XVal *)xarena_alloc(&ctx->arena, (size_t)xl.len * sizeof(XVal));
    if (xl.len > 0) memcpy(items, xl.items, (size_t)xl.len * sizeof(XVal));
    items[pos] = data;
    return xval_from_xlist((XList){items, xl.len});
}

/* Dicts: keys are strings or symbols (numbers count as their text), compared as bytes. */
static inline XStr xsh_dict_key(XCtx *ctx, XVal k, XLoc loc, const char *op) {
    switch (k.tag) {
    case XTAG_STR:
    case XTAG_SYM:
    case XTAG_INT:
    case XTAG_FLOAT:
        return xsh_val_to_xstr(ctx, k);
    default:
        xsh_raise(ctx, loc, "%s: key must be a string, got %s", op, xsh_typeof_cstr(k));
    }
}

static inline int xsh_dict_cmp(XStr a, XStr b) {
    uint32_t n = a.len < b.len ? a.len : b.len;
    int c = n > 0 ? memcmp(a.ptr, b.ptr, n) : 0;
    if (c != 0) return c;
    return a.len < b.len ? -1 : (a.len > b.len ? 1 : 0);
}

/* Index of the key if present (*found = true), else the index it would be inserted at. */
static inline uint32_t xsh_dict_find(XCtx *ctx, XVal d, XStr key, bool *found) {
    uint32_t lo = 0, hi = d.len;
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2;
        int c = xsh_dict_cmp(xsh_val_to_xstr(ctx, d.as.list[2 * mid]), key);
        if (c == 0) {
            *found = true;
            return mid;
        }
        if (c < 0) lo = mid + 1;
        else hi = mid;
    }
    *found = false;
    return lo;
}

static inline void xsh_require_dict(XCtx *ctx, XVal d, XLoc loc, const char *op) {
    if (d.tag != XTAG_DICT) {
        xsh_raise(ctx, loc, "%s: expected a dict, got %s", op, xsh_typeof_cstr(d));
    }
}

static inline XVal xsh_dict_set(XCtx *ctx, XVal d, XVal k, XVal v, XLoc loc) {
    xsh_require_dict(ctx, d, loc, "dict-set");
    XStr key = xsh_dict_key(ctx, k, loc, "dict-set");
    bool found = false;
    uint32_t at = xsh_dict_find(ctx, d, key, &found);
    uint32_t n = found ? d.len : d.len + 1;
    XVal * restrict pairs = (XVal *)xarena_alloc(&ctx->arena, (size_t)(2 * n + 1) * sizeof(XVal));
    if (at > 0) memcpy(pairs, d.as.list, (size_t)(2 * at) * sizeof(XVal));
    pairs[2 * at] = xval_from_xstr(key);
    pairs[2 * at + 1] = v;
    uint32_t rest = found ? d.len - at - 1 : d.len - at;
    uint32_t from = found ? at + 1 : at;
    if (rest > 0) memcpy(pairs + 2 * (at + 1), d.as.list + 2 * from, (size_t)(2 * rest) * sizeof(XVal));
    return xval_from_dict(pairs, n);
}

static inline XVal xsh_dict_new(XCtx *ctx, int argc, const XVal *argv, XLoc loc) {
    if (argc % 2 != 0) {
        xsh_raise(ctx, loc, "dict: expected key value pairs, got an odd number of arguments");
    }
    XVal d = xval_from_dict(NULL, 0);
    for (int i = 0; i < argc; i += 2) {
        XStr key = xsh_dict_key(ctx, argv[i], loc, "dict");
        bool found = false;
        xsh_dict_find(ctx, d, key, &found);
        if (found) {
            xsh_raise(ctx, loc, "dict: key \"%.*s\" given twice", (int)key.len, key.ptr);
        }
        d = xsh_dict_set(ctx, d, argv[i], argv[i + 1], loc);
    }
    return d;
}

static inline XVal xsh_dict_get(XCtx *ctx, int argc, const XVal *argv, XLoc loc) {
    xsh_require_dict(ctx, argv[0], loc, "dict-get");
    XStr key = xsh_dict_key(ctx, argv[1], loc, "dict-get");
    bool found = false;
    uint32_t at = xsh_dict_find(ctx, argv[0], key, &found);
    if (found) return argv[0].as.list[2 * at + 1];
    if (argc == 3) return argv[2];
    xsh_raise(ctx, loc, "dict-get: key \"%.*s\" not found", (int)key.len, key.ptr);
}

static inline XVal xsh_dict_del(XCtx *ctx, XVal d, XVal k, XLoc loc) {
    xsh_require_dict(ctx, d, loc, "dict-del");
    XStr key = xsh_dict_key(ctx, k, loc, "dict-del");
    bool found = false;
    uint32_t at = xsh_dict_find(ctx, d, key, &found);
    if (!found) return d;
    uint32_t n = d.len - 1;
    XVal * restrict pairs = (XVal *)xarena_alloc(&ctx->arena, (size_t)(2 * n + 1) * sizeof(XVal));
    if (at > 0) memcpy(pairs, d.as.list, (size_t)(2 * at) * sizeof(XVal));
    if (n > at) memcpy(pairs + 2 * at, d.as.list + 2 * (at + 1), (size_t)(2 * (n - at)) * sizeof(XVal));
    return xval_from_dict(pairs, n);
}

/* part 0 = keys, 1 = values, 2 = {key value} pairs */
static inline XVal xsh_dict_items(XCtx *ctx, XVal d, int part, XLoc loc, const char *op) {
    xsh_require_dict(ctx, d, loc, op);
    XVal * restrict items = (XVal *)xarena_alloc(&ctx->arena, (size_t)(d.len > 0 ? d.len : 1) * sizeof(XVal));
    for (uint32_t i = 0; i < d.len; i++) {
        if (part == 2) {
            XVal * restrict pair = (XVal *)xarena_alloc(&ctx->arena, 2 * sizeof(XVal));
            pair[0] = d.as.list[2 * i];
            pair[1] = d.as.list[2 * i + 1];
            items[i] = xval_from_xlist((XList){pair, 2});
        } else {
            items[i] = d.as.list[2 * i + part];
        }
    }
    return xval_from_xlist((XList){items, d.len});
}

static inline XVal xsh_lrange(XCtx * restrict ctx, XVal list, XVal start_v, XVal end_v, XLoc loc) {
    if (list.tag != XTAG_LIST && list.tag != XTAG_INTLIST) {
        xsh_raise(ctx, loc, "lrange: expected a list, got %s", xsh_typeof_cstr(list));
    }
    int64_t llen = (int64_t)list.len;
    int64_t s = 0;
    XStr ss = xsh_val_to_xstr(ctx, start_v);
    if (ss.len == 5 && memcmp(ss.ptr, "start", 5) == 0) {
        s = 0;
    } else {
        s = xsh_val_to_int64(ctx, start_v, loc, "lrange start");
    }
    int64_t e = 0;
    XStr es = xsh_val_to_xstr(ctx, end_v);
    if (es.len == 3 && memcmp(es.ptr, "end", 3) == 0) {
        e = llen;
    } else {
        e = xsh_val_to_int64(ctx, end_v, loc, "lrange end");
    }
    if (s < 0 || e > llen || s > e) {
        xsh_raise(ctx, loc, "lrange: bounds [%lld:%lld] out of range for list of length %lld", (long long)s, (long long)e, (long long)llen);
    }
    uint32_t n = (uint32_t)(e - s);
    if (list.tag == XTAG_INTLIST) {
        return xval_from_xintlist((XIntList){list.as.ilist + s, n});
    }
    return xval_from_xlist((XList){list.as.list + s, n});
}

static inline XIntList xsh_range_loop(XCtx * restrict ctx, int64_t start, int64_t end, int64_t step, XLoc loc) {
    if (step <= 0 && start <= end) {
        xsh_raise(ctx, loc, "range: step must be positive when start <= end");
    }
    if (start > end) {
        return (XIntList){NULL, 0};
    }
    int64_t count = (end - start) / step + 1;
    int64_t * restrict items = (int64_t *)xarena_alloc(&ctx->arena, (size_t)count * sizeof(int64_t));
    int64_t cur = start;
    for (int64_t i = 0; i < count; i++) {
        items[i] = cur;
        cur += step;
    }
    return (XIntList){items, (uint32_t)count};
}

static inline XVal xsh_reverse_val(XCtx * restrict ctx, XVal list, XLoc loc) {
    if (list.tag == XTAG_INTLIST) {
        uint32_t n = list.len;
        const int64_t * restrict src = list.as.ilist;
        int64_t * restrict items = (int64_t *)xarena_alloc(&ctx->arena, (size_t)n * sizeof(int64_t));
        for (uint32_t i = 0; i < n; i++) items[i] = src[n - 1 - i];
        return xval_from_xintlist((XIntList){items, n});
    }
    XList xl = xsh_val_to_xlist(ctx, list, loc, "reverse");
    uint32_t n = xl.len;
    const XVal * restrict src = xl.items;
    XVal * restrict items = (XVal *)xarena_alloc(&ctx->arena, (size_t)n * sizeof(XVal));
    for (uint32_t i = 0; i < n; i++) items[i] = src[n - 1 - i];
    return xval_from_xlist((XList){items, n});
}

static inline XList xsh_split(XCtx *ctx, XStr text, XStr delim) {
    const char *s = text.ptr ? text.ptr : "";
    size_t slen = text.len;
    const char *d = delim.ptr ? delim.ptr : "";
    size_t dlen = delim.len;

    if (dlen == 0) {
        size_t cap = slen > 0 ? slen : 1;
        XVal *items = (XVal *)xarena_alloc(&ctx->arena, cap * sizeof(XVal));
        uint32_t count = 0;
        size_t i = 0;
        while (i < slen) {
            unsigned char c = (unsigned char)s[i];
            size_t rlen = 1;
            if ((c & 0xE0u) == 0xC0u && i + 1 < slen) rlen = 2;
            else if ((c & 0xF0u) == 0xE0u && i + 2 < slen) rlen = 3;
            else if ((c & 0xF8u) == 0xF0u && i + 3 < slen) rlen = 4;
            items[count++] = xval_str_arena(ctx, s + i, rlen);
            i += rlen;
        }
        return (XList){items, count};
    }

    uint32_t count = 1;
    size_t pos = 0;
    while (pos + dlen <= slen) {
        if (memcmp(s + pos, d, dlen) == 0) {
            count++;
            pos += dlen;
        } else {
            pos++;
        }
    }
    XVal *items = (XVal *)xarena_alloc(&ctx->arena, (size_t)count * sizeof(XVal));
    uint32_t idx = 0;
    size_t start = 0;
    pos = 0;
    while (pos + dlen <= slen) {
        if (memcmp(s + pos, d, dlen) == 0) {
            items[idx++] = xval_str_arena(ctx, s + start, pos - start);
            pos += dlen;
            start = pos;
        } else {
            pos++;
        }
    }
    items[idx++] = xval_str_arena(ctx, s + start, slen - start);
    return (XList){items, count};
}

static inline XStr xsh_join(XCtx *ctx, XVal list, XStr delim, XLoc loc) {
    if (list.tag != XTAG_LIST && list.tag != XTAG_INTLIST) {
        xsh_raise(ctx, loc, "join: first argument must be a list, got %s", xsh_typeof_cstr(list));
    }
    if (list.len == 0) return (XStr){"", 0, 0};
    if (list.tag == XTAG_INTLIST) {
        size_t cap = (size_t)list.len * (12 + delim.len) + 16;
        char *buf = (char *)malloc(cap);
        size_t pos = 0;
        for (uint32_t i = 0; i < list.len; i++) {
            char nb[32];
            int nl = snprintf(nb, sizeof(nb), "%lld", (long long)list.as.ilist[i]);
            size_t need = pos + (size_t)nl + delim.len + 2;
            if (need > cap) {
                cap = need * 2;
                buf = (char *)realloc(buf, cap);
            }
            if (i > 0 && delim.len > 0) {
                memcpy(buf + pos, delim.ptr, delim.len);
                pos += delim.len;
            }
            memcpy(buf + pos, nb, (size_t)nl);
            pos += (size_t)nl;
        }
        char *out = xarena_strdup(&ctx->arena, buf, pos);
        free(buf);
        return (XStr){out, (uint32_t)pos, 0};
    }
    size_t total = (size_t)(list.len - 1) * delim.len;
    XStr *strs = (XStr *)malloc((size_t)list.len * sizeof(XStr));
    for (uint32_t i = 0; i < list.len; i++) {
        XVal el = list.as.list[i];
        if (el.tag == XTAG_LIST || el.tag == XTAG_INTLIST) {
            free(strs);
            xsh_raise(ctx, loc, "join: every element must be a string; a nested list cannot be joined");
        }
        strs[i] = xsh_val_to_xstr(ctx, el);
        total += strs[i].len;
    }
    char *out = (char *)xarena_alloc(&ctx->arena, total + 1);
    size_t pos = 0;
    for (uint32_t i = 0; i < list.len; i++) {
        if (i > 0 && delim.len > 0) {
            memcpy(out + pos, delim.ptr, delim.len);
            pos += delim.len;
        }
        if (strs[i].len > 0) {
            memcpy(out + pos, strs[i].ptr, strs[i].len);
            pos += strs[i].len;
        }
    }
    out[pos] = '\0';
    free(strs);
    return (XStr){out, (uint32_t)pos, 0};
}

static inline XStr xsh_chr(XCtx *ctx, int64_t cp, XLoc loc) {
    if (cp < 0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) {
        xsh_raise(ctx, loc, "chr: %lld is not a valid Unicode code point", (long long)cp);
    }
    char buf[5];
    uint32_t len = 0;
    if (cp <= 0x7F) {
        buf[0] = (char)cp;
        len = 1;
    } else if (cp <= 0x7FF) {
        buf[0] = (char)(0xC0 | (cp >> 6));
        buf[1] = (char)(0x80 | (cp & 0x3F));
        len = 2;
    } else if (cp <= 0xFFFF) {
        buf[0] = (char)(0xE0 | (cp >> 12));
        buf[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
        buf[2] = (char)(0x80 | (cp & 0x3F));
        len = 3;
    } else {
        buf[0] = (char)(0xF0 | (cp >> 18));
        buf[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
        buf[2] = (char)(0x80 | ((cp >> 6) & 0x3F));
        buf[3] = (char)(0x80 | (cp & 0x3F));
        len = 4;
    }
    char *p = xarena_strdup(&ctx->arena, buf, len);
    return (XStr){p, len, 0};
}

static inline XStr xsh_trim_right(XCtx *ctx, XStr s) {
    size_t n = s.len;
    while (n > 0) {
        char c = s.ptr[n - 1];
        if (c == ' ' || c == '\t' || c == '\r' || c == '\n') n--;
        else break;
    }
    char *p = xarena_strdup(&ctx->arena, s.ptr ? s.ptr : "", n);
    return (XStr){p, (uint32_t)n, 0};
}

static inline XStr xsh_puts_vals(XCtx *ctx, int argc, const XVal *argv, bool newline) {
    size_t cap = 64;
    char *buf = (char *)malloc(cap);
    size_t pos = 0;
    for (int i = 0; i < argc; i++) {
        XStr s = xsh_val_to_xstr(ctx, argv[i]);
        size_t need = pos + s.len + 2;
        if (need > cap) {
            cap = need * 2;
            buf = (char *)realloc(buf, cap);
        }
        if (i > 0) buf[pos++] = ' ';
        if (s.len > 0) {
            memcpy(buf + pos, s.ptr, s.len);
            pos += s.len;
        }
    }
    fwrite(buf, 1, pos, stdout);
    if (newline) putchar('\n');
    fflush(stdout);
    char *out = xarena_strdup(&ctx->arena, buf, pos);
    free(buf);
    return (XStr){out, (uint32_t)pos, 0};
}

static inline XStr xsh_format_vals(XCtx *ctx, int argc, const XVal *argv) {
    size_t cap = 64;
    char *buf = (char *)malloc(cap);
    size_t pos = 0;
    for (int i = 0; i < argc; i++) {
        XStr s = xsh_val_to_xstr(ctx, argv[i]);
        size_t need = pos + s.len + 2;
        if (need > cap) {
            cap = need * 2;
            buf = (char *)realloc(buf, cap);
        }
        if (i > 0) buf[pos++] = ' ';
        if (s.len > 0) {
            memcpy(buf + pos, s.ptr, s.len);
            pos += s.len;
        }
    }
    char *out = xarena_strdup(&ctx->arena, buf, pos);
    free(buf);
    return (XStr){out, (uint32_t)pos, 0};
}

static inline XStr xsh_getenv_req(XCtx *ctx, const char *name, XLoc loc) {
    pthread_mutex_lock(&g_env_mu);
    const char *v = getenv(name);
    if (!v) {
        pthread_mutex_unlock(&g_env_mu);
        xsh_raise(ctx, loc, "Global variable $%s not found. You must define a variable before you use it.", name);
    }
    size_t l = strlen(v);
    char *dup = xarena_strdup(&ctx->arena, v, l);
    pthread_mutex_unlock(&g_env_mu);
    return (XStr){dup, (uint32_t)l, 0};
}

static inline void xsh_setenv_val(XCtx *ctx, const char *name, XVal val, XLoc loc) {
    if (val.tag == XTAG_LIST || val.tag == XTAG_INTLIST) {
        xsh_raise(ctx, loc, "set: value must be a string, got a list. Variables are environment variables; use join to make a string, or keep the list in a `with` binding.");
    }
    if (val.tag == XTAG_DICT) {
        xsh_raise(ctx, loc, "set: value must be a string, got a dict. Variables are environment variables; keep the dict in a `with` binding.");
    }
    XStr s = xsh_val_to_xstr(ctx, val);
    char *cval = xarena_strdup(&ctx->arena, s.ptr, s.len);
    pthread_mutex_lock(&g_env_mu);
    setenv(name, cval, 1);
    pthread_mutex_unlock(&g_env_mu);
}

static inline XStr xsh_cwd(XCtx *ctx) {
    char buf[PATH_MAX];
    if (!getcwd(buf, sizeof(buf))) return (XStr){"", 0, 0};
    size_t l = strlen(buf);
    return (XStr){xarena_strdup(&ctx->arena, buf, l), (uint32_t)l, 0};
}

static inline void xsh_change_dir(XCtx *ctx, const char *target, XLoc loc) {
    char expanded[PATH_MAX];
    if (target && target[0] == '~' && (target[1] == '\0' || target[1] == '/')) {
        const char *home = getenv("HOME");
        if (home && home[0]) {
            snprintf(expanded, sizeof(expanded), "%s%s", home, target + 1);
            target = expanded;
        }
    }
    char prev[PATH_MAX];
    if (!getcwd(prev, sizeof(prev))) prev[0] = '\0';
    if (chdir(target) != 0) {
        xsh_raise(ctx, loc, "cd: %s: %s", target, strerror(errno));
    }
    char cur[PATH_MAX];
    if (!getcwd(cur, sizeof(cur))) cur[0] = '\0';
    pthread_mutex_lock(&g_env_mu);
    setenv("OLDPWD", prev, 1);
    setenv("PWD", cur, 1);
    pthread_mutex_unlock(&g_env_mu);
    xsh_record_dir(cur);
}

static inline XList xsh_dirs(XCtx *ctx) {
    pthread_mutex_lock(&g_env_mu);
    XVal *tmp = (XVal *)malloc((g_dir_history_len + 1) * sizeof(XVal));
    uint32_t count = 0;
    for (size_t ri = g_dir_history_len; ri > 0; ri--) {
        const char *d = g_dir_history[ri - 1];
        bool seen = false;
        for (size_t k = ri; k < g_dir_history_len; k++) {
            if (strcmp(g_dir_history[k], d) == 0) {
                seen = true;
                break;
            }
        }
        if (!seen) {
            tmp[count++] = xval_str_arena(ctx, d, strlen(d));
        }
    }
    pthread_mutex_unlock(&g_env_mu);
    XVal *items = (XVal *)xarena_alloc(&ctx->arena, (size_t)count * sizeof(XVal));
    if (count > 0) memcpy(items, tmp, (size_t)count * sizeof(XVal));
    free(tmp);
    return (XList){items, count};
}

static int g_xsh_argc = 0;
static char **g_xsh_argv = NULL;

static inline void xsh_init_args(int argc, char **argv) {
    g_xsh_argc = argc;
    g_xsh_argv = argv;
}

static inline XList xsh_argv_list(XCtx *ctx) {
    if (g_xsh_argc <= 1 || !g_xsh_argv) return (XList){NULL, 0};
    uint32_t n = (uint32_t)(g_xsh_argc - 1);
    XVal * restrict items = (XVal *)xarena_alloc(&ctx->arena, (size_t)n * sizeof(XVal));
    for (uint32_t i = 0; i < n; i++) {
        const char *s = g_xsh_argv[i + 1] ? g_xsh_argv[i + 1] : "";
        items[i] = xval_str_arena(ctx, s, strlen(s));
    }
    return (XList){items, n};
}

static inline void xsh_writefile(XCtx *ctx, const char *path, XStr data, XLoc loc) {
    FILE *f = fopen(path, "wb");
    if (!f) {
        xsh_raise(ctx, loc, "writefile: open %s: %s", path, strerror(errno));
    }
    if (data.len > 0 && data.ptr) {
        size_t wrote = fwrite(data.ptr, 1, (size_t)data.len, f);
        if (wrote != (size_t)data.len) {
            fclose(f);
            xsh_raise(ctx, loc, "writefile: write %s: %s", path, strerror(errno));
        }
    }
    if (fclose(f) != 0) {
        xsh_raise(ctx, loc, "writefile: close %s: %s", path, strerror(errno));
    }
}

static inline int64_t xsh_ord(XStr s) {
    if (!s.ptr || s.len == 0) return 0;
    return (int64_t)(unsigned char)s.ptr[0];
}

static inline XStr xsh_substr(XCtx *ctx, XStr s, int64_t start, int64_t len) {
    if (!s.ptr || s.len == 0 || len <= 0) return (XStr){"", 0, 0};
    if (start < 0) start = 0;
    if ((uint64_t)start >= (uint64_t)s.len) return (XStr){"", 0, 0};
    int64_t avail = (int64_t)s.len - start;
    if (len > avail) len = avail;
    char *dst = xarena_strdup(&ctx->arena, s.ptr + start, (size_t)len);
    return (XStr){dst, (uint32_t)len, 0};
}

/* Byte index of the first occurrence of sub in s at or after start, or -1. */
static inline int64_t xsh_string_find(XStr s, XStr sub, int64_t start) {
    if (start < 0) start = 0;
    if ((uint64_t)start > (uint64_t)s.len) return -1;
    if (sub.len == 0) return start;
    if (sub.len > s.len) return -1;
    for (uint32_t i = (uint32_t)start; i + sub.len <= s.len; i++) {
        if (s.ptr[i] == sub.ptr[0] && memcmp(s.ptr + i, sub.ptr, sub.len) == 0) return (int64_t)i;
    }
    return -1;
}

/* s with every non-overlapping occurrence of old replaced by repl, left to right. */
static inline XStr xsh_string_replace(XCtx *ctx, XStr s, XStr old, XStr repl, XLoc loc) {
    if (old.len == 0) {
        xsh_raise(ctx, loc, "string-replace: the text to replace must not be empty");
    }
    size_t cap = (size_t)s.len + 16;
    char *buf = (char *)malloc(cap);
    size_t pos = 0;
    uint32_t i = 0;
    while (i < s.len) {
        int64_t at = xsh_string_find(s, old, i);
        uint32_t end = at < 0 ? s.len : (uint32_t)at;
        size_t need = pos + (end - i) + (at < 0 ? 0 : repl.len) + 1;
        if (need > cap) {
            cap = need * 2;
            buf = (char *)realloc(buf, cap);
        }
        memcpy(buf + pos, s.ptr + i, end - i);
        pos += end - i;
        if (at < 0) break;
        if (repl.len > 0) memcpy(buf + pos, repl.ptr, repl.len);
        pos += repl.len;
        i = end + old.len;
    }
    char *out = xarena_strdup(&ctx->arena, buf, pos);
    free(buf);
    return (XStr){out, (uint32_t)pos, 0};
}

static inline XList xsh_readline(XCtx *ctx) {
    size_t cap = 256;
    size_t len = 0;
    char *buf = (char *)malloc(cap);
    if (!buf) return (XList){NULL, 0};
    int ch;
    while ((ch = fgetc(stdin)) != EOF) {
        if (ch == '\n') break;
        if (len + 1 >= cap) {
            cap *= 2;
            buf = (char *)realloc(buf, cap);
        }
        buf[len++] = (char)ch;
    }
    if (ch == EOF && len == 0) {
        free(buf);
        XVal * restrict items = (XVal *)xarena_alloc(&ctx->arena, 2 * sizeof(XVal));
        items[0] = xval_int(0);
        items[1] = xval_str_static("", 0);
        return (XList){items, 2};
    }
    if (len > 0 && buf[len - 1] == '\r') len--;
    char *out = xarena_strdup(&ctx->arena, buf, len);
    free(buf);
    XVal * restrict items = (XVal *)xarena_alloc(&ctx->arena, 2 * sizeof(XVal));
    items[0] = xval_int(1);
    items[1] = xval_from_xstr((XStr){out, (uint32_t)len, 0});
    return (XList){items, 2};
}

static inline XList xsh_realpath_info(XCtx *ctx, const char *path) {
    char resolved[PATH_MAX];
    if (!realpath(path, resolved)) {
        XVal * restrict items = (XVal *)xarena_alloc(&ctx->arena, 3 * sizeof(XVal));
        items[0] = xval_int(0);
        items[1] = xval_str_static("", 0);
        items[2] = xval_str_static("", 0);
        return (XList){items, 3};
    }
    char dirbuf[PATH_MAX];
    strncpy(dirbuf, resolved, sizeof(dirbuf) - 1);
    dirbuf[sizeof(dirbuf) - 1] = '\0';
    char *dir = dirname(dirbuf);
    XVal * restrict items = (XVal *)xarena_alloc(&ctx->arena, 3 * sizeof(XVal));
    items[0] = xval_int(1);
    items[1] = xval_str_arena(ctx, resolved, strlen(resolved));
    items[2] = xval_str_arena(ctx, dir, strlen(dir));
    return (XList){items, 3};
}

static inline int64_t xsh_file_exists(const char *path) {
    struct stat st;
    return stat(path, &st) == 0 ? 1 : 0;
}

static struct termios g_xsh_orig_termios;
static bool g_xsh_tty_raw = false;
static bool g_xsh_tty_atexit_reg = false;

static void xsh_tty_restore_atexit(void) {
    if (g_xsh_tty_raw) {
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &g_xsh_orig_termios);
        g_xsh_tty_raw = false;
    }
}

static inline int64_t xsh_tty_raw_enter(void) {
    if (!isatty(STDIN_FILENO)) return 0;
    if (g_xsh_tty_raw) return 1;
    if (tcgetattr(STDIN_FILENO, &g_xsh_orig_termios) != 0) return 0;
    if (!g_xsh_tty_atexit_reg) {
        atexit(xsh_tty_restore_atexit);
        g_xsh_tty_atexit_reg = true;
    }
    struct termios raw = g_xsh_orig_termios;
    raw.c_iflag &= ~(unsigned long)(BRKINT | ICRNL | INPCK | ISTRIP | IXON);
    raw.c_cflag |= (unsigned long)(CS8);
    raw.c_lflag &= ~(unsigned long)(ECHO | ICANON | IEXTEN | ISIG);
    raw.c_cc[VMIN] = 1;
    raw.c_cc[VTIME] = 0;
    if (tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw) != 0) return 0;
    g_xsh_tty_raw = true;
    return 1;
}

static inline void xsh_tty_raw_exit(void) {
    if (g_xsh_tty_raw) {
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &g_xsh_orig_termios);
        g_xsh_tty_raw = false;
    }
}

static inline XList xsh_tty_size(XCtx *ctx) {
    struct winsize ws;
    int64_t rows = 24, cols = 80;
    if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == 0 && ws.ws_col > 0) {
        rows = ws.ws_row > 0 ? ws.ws_row : 24;
        cols = ws.ws_col;
    }
    XVal * restrict items = (XVal *)xarena_alloc(&ctx->arena, 2 * sizeof(XVal));
    items[0] = xval_int(rows);
    items[1] = xval_int(cols);
    return (XList){items, 2};
}

static inline int xsh_tty_read_byte_timeout(int ms, unsigned char *out) {
    struct pollfd pfd;
    pfd.fd = STDIN_FILENO;
    pfd.events = POLLIN;
    int rc = poll(&pfd, 1, ms);
    if (rc <= 0) return 0;
    ssize_t n = read(STDIN_FILENO, out, 1);
    return n == 1 ? 1 : 0;
}

static inline XList xsh_tty_key_pair(XCtx *ctx, const char *kind, const char *text, size_t tlen) {
    XVal * restrict items = (XVal *)xarena_alloc(&ctx->arena, 2 * sizeof(XVal));
    items[0] = xval_str_arena(ctx, kind, strlen(kind));
    items[1] = xval_str_arena(ctx, text, tlen);
    return (XList){items, 2};
}

static inline XList xsh_tty_read_key(XCtx *ctx) {
    unsigned char b = 0;
    ssize_t n = read(STDIN_FILENO, &b, 1);
    if (n <= 0) return xsh_tty_key_pair(ctx, "EOF", "", 0);
    if (b == '\r' || b == '\n') return xsh_tty_key_pair(ctx, "ENTER", "", 0);
    if (b == 9) return xsh_tty_key_pair(ctx, "TAB", "", 0);
    if (b == 127 || b == 8) return xsh_tty_key_pair(ctx, "BACKSPACE", "", 0);
    if (b == 1) return xsh_tty_key_pair(ctx, "CTRL_A", "", 0);
    if (b == 3) return xsh_tty_key_pair(ctx, "CTRL_C", "", 0);
    if (b == 4) return xsh_tty_key_pair(ctx, "CTRL_D", "", 0);
    if (b == 5) return xsh_tty_key_pair(ctx, "CTRL_E", "", 0);
    if (b == 7) return xsh_tty_key_pair(ctx, "CTRL_G", "", 0);
    if (b == 11) return xsh_tty_key_pair(ctx, "CTRL_K", "", 0);
    if (b == 18) return xsh_tty_key_pair(ctx, "CTRL_R", "", 0);
    if (b == 21) return xsh_tty_key_pair(ctx, "CTRL_U", "", 0);
    if (b == 23) return xsh_tty_key_pair(ctx, "CTRL_W", "", 0);
    if (b == 27) {
        unsigned char seq[8];
        if (!xsh_tty_read_byte_timeout(30, &seq[0])) return xsh_tty_key_pair(ctx, "ESC", "", 0);
        if (seq[0] == '[') {
            if (!xsh_tty_read_byte_timeout(30, &seq[1])) return xsh_tty_key_pair(ctx, "ESC", "", 0);
            if (seq[1] == 'A') return xsh_tty_key_pair(ctx, "UP", "", 0);
            if (seq[1] == 'B') return xsh_tty_key_pair(ctx, "DOWN", "", 0);
            if (seq[1] == 'C') return xsh_tty_key_pair(ctx, "RIGHT", "", 0);
            if (seq[1] == 'D') return xsh_tty_key_pair(ctx, "LEFT", "", 0);
            if (seq[1] == 'H') return xsh_tty_key_pair(ctx, "HOME", "", 0);
            if (seq[1] == 'F') return xsh_tty_key_pair(ctx, "END", "", 0);
            if (seq[1] >= '0' && seq[1] <= '9') {
                unsigned char s2 = 0, s3 = 0;
                if (!xsh_tty_read_byte_timeout(30, &s2)) return xsh_tty_key_pair(ctx, "ESC", "", 0);
                if (s2 == '~') {
                    if (seq[1] == '3') return xsh_tty_key_pair(ctx, "DELETE", "", 0);
                    if (seq[1] == '5') return xsh_tty_key_pair(ctx, "PGUP", "", 0);
                    if (seq[1] == '6') return xsh_tty_key_pair(ctx, "PGDN", "", 0);
                    if (seq[1] == '1' || seq[1] == '7') return xsh_tty_key_pair(ctx, "HOME", "", 0);
                    if (seq[1] == '4' || seq[1] == '8') return xsh_tty_key_pair(ctx, "END", "", 0);
                } else if (s2 >= '0' && s2 <= '9') {
                    if (xsh_tty_read_byte_timeout(30, &s3) && s3 == '~') {
                        int code = (seq[1] - '0') * 10 + (s2 - '0');
                        if (code == 15) return xsh_tty_key_pair(ctx, "F5", "", 0);
                        if (code == 17) return xsh_tty_key_pair(ctx, "F6", "", 0);
                        if (code == 18) return xsh_tty_key_pair(ctx, "F7", "", 0);
                        if (code == 19) return xsh_tty_key_pair(ctx, "F8", "", 0);
                        if (code == 20) return xsh_tty_key_pair(ctx, "F9", "", 0);
                        if (code == 21) return xsh_tty_key_pair(ctx, "F10", "", 0);
                    }
                }
            }
            return xsh_tty_key_pair(ctx, "ESC", "", 0);
        }
        if (seq[0] == 'O') {
            if (!xsh_tty_read_byte_timeout(30, &seq[1])) return xsh_tty_key_pair(ctx, "ESC", "", 0);
            if (seq[1] == 'P') return xsh_tty_key_pair(ctx, "F1", "", 0);
            if (seq[1] == 'Q') return xsh_tty_key_pair(ctx, "F2", "", 0);
            if (seq[1] == 'R') return xsh_tty_key_pair(ctx, "F3", "", 0);
            if (seq[1] == 'S') return xsh_tty_key_pair(ctx, "F4", "", 0);
            if (seq[1] == 'H') return xsh_tty_key_pair(ctx, "HOME", "", 0);
            if (seq[1] == 'F') return xsh_tty_key_pair(ctx, "END", "", 0);
            return xsh_tty_key_pair(ctx, "ESC", "", 0);
        }
        return xsh_tty_key_pair(ctx, "ESC", "", 0);
    }
    if (b < 32) return xsh_tty_key_pair(ctx, "NONE", "", 0);
    char utf8[4];
    utf8[0] = (char)b;
    size_t ulen = 1;
    if ((b & 0xE0u) == 0xC0u) ulen = 2;
    else if ((b & 0xF0u) == 0xE0u) ulen = 3;
    else if ((b & 0xF8u) == 0xF0u) ulen = 4;
    for (size_t k = 1; k < ulen; k++) {
        unsigned char nb = 0;
        if (read(STDIN_FILENO, &nb, 1) != 1) { ulen = k; break; }
        utf8[k] = (char)nb;
    }
    return xsh_tty_key_pair(ctx, "CHAR", utf8, ulen);
}

static inline XList xsh_list_dirs(XCtx *ctx, const char *dir) {
    DIR *dp = opendir(dir && dir[0] ? dir : ".");
    if (!dp) return (XList){NULL, 0};
    size_t cap = 32, len = 0;
    XVal *tmp = (XVal *)malloc(cap * sizeof(XVal));
    struct dirent *de;
    char full[PATH_MAX];
    while ((de = readdir(dp)) != NULL) {
        if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
        snprintf(full, sizeof(full), "%s/%s", dir && dir[0] ? dir : ".", de->d_name);
        struct stat st;
        if (stat(full, &st) == 0 && S_ISDIR(st.st_mode)) {
            if (len == cap) { cap *= 2; tmp = (XVal *)realloc(tmp, cap * sizeof(XVal)); }
            tmp[len++] = xval_str_arena(ctx, de->d_name, strlen(de->d_name));
        }
    }
    closedir(dp);
    XVal * restrict items = (XVal *)xarena_alloc(&ctx->arena, (len ? len : 1) * sizeof(XVal));
    if (len > 0) memcpy(items, tmp, len * sizeof(XVal));
    free(tmp);
    return (XList){items, (uint32_t)len};
}

static inline XList xsh_path_execs(XCtx *ctx) {
    const char *path_env = getenv("PATH");
    if (!path_env || !path_env[0]) return (XList){NULL, 0};
    char *copy = strdup(path_env);
    size_t cap = 256, len = 0;
    XVal *tmp = (XVal *)malloc(cap * sizeof(XVal));
    char *saveptr = NULL;
    char full[PATH_MAX];
    for (char *dir = strtok_r(copy, ":", &saveptr); dir; dir = strtok_r(NULL, ":", &saveptr)) {
        DIR *dp = opendir(dir);
        if (!dp) continue;
        struct dirent *de;
        while ((de = readdir(dp)) != NULL) {
            if (de->d_name[0] == '.') continue;
            snprintf(full, sizeof(full), "%s/%s", dir, de->d_name);
            struct stat st;
            if (stat(full, &st) == 0 && S_ISREG(st.st_mode) && access(full, X_OK) == 0) {
                if (len == cap) { cap *= 2; tmp = (XVal *)realloc(tmp, cap * sizeof(XVal)); }
                tmp[len++] = xval_str_arena(ctx, de->d_name, strlen(de->d_name));
            }
        }
        closedir(dp);
    }
    free(copy);
    XVal * restrict items = (XVal *)xarena_alloc(&ctx->arena, (len ? len : 1) * sizeof(XVal));
    if (len > 0) memcpy(items, tmp, len * sizeof(XVal));
    free(tmp);
    return (XList){items, (uint32_t)len};
}

static inline XStr xsh_loadfile(XCtx *ctx, const char *path, XLoc loc) {
    FILE *f = fopen(path, "rb");
    if (!f) {
        xsh_raise(ctx, loc, "loadfile: open %s: %s", path, strerror(errno));
    }
    if (fseek(f, 0, SEEK_END) != 0) {
        fclose(f);
        xsh_raise(ctx, loc, "loadfile: seek %s: %s", path, strerror(errno));
    }
    long sz = ftell(f);
    if (sz < 0) {
        fclose(f);
        xsh_raise(ctx, loc, "loadfile: tell %s: %s", path, strerror(errno));
    }
    rewind(f);
    char *buf = (char *)xarena_alloc(&ctx->arena, (size_t)sz + 1);
    size_t got = fread(buf, 1, (size_t)sz, f);
    fclose(f);
    buf[got] = '\0';
    return (XStr){buf, (uint32_t)got, 0};
}

static inline XList xsh_glob(XCtx *ctx, const char *pattern, XLoc loc) {
    glob_t g;
    memset(&g, 0, sizeof(g));
    int rc = glob(pattern, 0, NULL, &g);
    if (rc == GLOB_NOMATCH) {
        globfree(&g);
        return (XList){NULL, 0};
    }
    if (rc != 0) {
        globfree(&g);
        xsh_raise(ctx, loc, "glob: failed for pattern %s", pattern);
    }
    XVal *items = (XVal *)xarena_alloc(&ctx->arena, g.gl_pathc * sizeof(XVal));
    for (size_t i = 0; i < g.gl_pathc; i++) {
        items[i] = xval_str_arena(ctx, g.gl_pathv[i], strlen(g.gl_pathv[i]));
    }
    uint32_t n = (uint32_t)g.gl_pathc;
    globfree(&g);
    return (XList){items, n};
}

static inline XList xsh_files(XCtx *ctx, const char *dir, XLoc loc) {
    DIR *d = opendir(dir);
    if (!d) {
        xsh_raise(ctx, loc, "files: open %s: %s", dir, strerror(errno));
    }
    size_t cap = 32;
    size_t count = 0;
    XVal *tmp = (XVal *)malloc(cap * sizeof(XVal));
    struct dirent *ent;
    while ((ent = readdir(d)) != NULL) {
        if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0) continue;
        if (count == cap) {
            cap *= 2;
            tmp = (XVal *)realloc(tmp, cap * sizeof(XVal));
        }
        tmp[count++] = xval_str_arena(ctx, ent->d_name, strlen(ent->d_name));
    }
    closedir(d);
    XVal *items = (XVal *)xarena_alloc(&ctx->arena, count * sizeof(XVal));
    if (count > 0) memcpy(items, tmp, count * sizeof(XVal));
    free(tmp);
    return (XList){items, (uint32_t)count};
}

static inline XStr xsh_now(XCtx *ctx, const char *go_layout) {
    time_t t = time(NULL);
    struct tm tmv;
    localtime_r(&t, &tmv);
    char buf[128];
    if (!go_layout || strcmp(go_layout, "15:04:05") == 0) {
        snprintf(buf, sizeof(buf), "%02d:%02d:%02d", tmv.tm_hour, tmv.tm_min, tmv.tm_sec);
    } else if (strcmp(go_layout, "2006") == 0) {
        snprintf(buf, sizeof(buf), "%04d", tmv.tm_year + 1900);
    } else if (strcmp(go_layout, "2006-01-02") == 0) {
        snprintf(buf, sizeof(buf), "%04d-%02d-%02d", tmv.tm_year + 1900, tmv.tm_mon + 1, tmv.tm_mday);
    } else {
        /* Fallback strftime-compatible formatting with Go-token substitution */
        snprintf(buf, sizeof(buf), "%04d-%02d-%02d %02d:%02d:%02d",
                 tmv.tm_year + 1900, tmv.tm_mon + 1, tmv.tm_mday,
                 tmv.tm_hour, tmv.tm_min, tmv.tm_sec);
    }
    size_t l = strlen(buf);
    return (XStr){xarena_strdup(&ctx->arena, buf, l), (uint32_t)l, 0};
}

static inline XStr xsh_hostname(XCtx *ctx) {
    char buf[256];
    if (gethostname(buf, sizeof(buf)) != 0) return (XStr){"", 0, 0};
    buf[sizeof(buf) - 1] = '\0';
    size_t l = strlen(buf);
    return (XStr){xarena_strdup(&ctx->arena, buf, l), (uint32_t)l, 0};
}

static inline XStr xsh_username(XCtx *ctx) {
    struct passwd *pw = getpwuid(getuid());
    const char *u = (pw && pw->pw_name) ? pw->pw_name : getenv("USER");
    if (!u) return (XStr){"", 0, 0};
    size_t l = strlen(u);
    return (XStr){xarena_strdup(&ctx->arena, u, l), (uint32_t)l, 0};
}

/* =========================================================================
 * External Process Execution, PATH Lookup & Guardian
 * ========================================================================= */

static inline bool xsh_is_exec_file(const char *path) {
    struct stat st;
    if (stat(path, &st) != 0) return false;
    if (!S_ISREG(st.st_mode)) return false;
    return (st.st_mode & 0111) != 0;
}

static inline char *xsh_search_path(const char *name) {
    if (!name || !name[0]) return NULL;
    if (strchr(name, '/') != NULL || strchr(name, '\\') != NULL) {
        if (xsh_is_exec_file(name)) return strdup(name);
        return NULL;
    }
    pthread_mutex_lock(&g_env_mu);
    const char *path_env = getenv("PATH");
    char *path_copy = path_env ? strdup(path_env) : strdup("");
    pthread_mutex_unlock(&g_env_mu);

    char *save = NULL;
    for (char *dir = strtok_r(path_copy, ":", &save); dir != NULL; dir = strtok_r(NULL, ":", &save)) {
        size_t dl = strlen(dir);
        size_t nl = strlen(name);
        char *cand = (char *)malloc(dl + nl + 2);
        memcpy(cand, dir, dl);
        cand[dl] = '/';
        memcpy(cand + dl + 1, name, nl);
        cand[dl + 1 + nl] = '\0';
        if (xsh_is_exec_file(cand)) {
            free(path_copy);
            return cand;
        }
        free(cand);
    }
    free(path_copy);
    return NULL;
}

static inline void xsh_flatten_cmd_words(XCtx *ctx, int argc, const XVal *argv, char ***out_vec, int *out_len, int *out_cap) {
    for (int i = 0; i < argc; i++) {
        XVal v = argv[i];
        if (v.tag == XTAG_LIST) {
            xsh_flatten_cmd_words(ctx, (int)v.len, v.as.list, out_vec, out_len, out_cap);
        } else if (v.tag == XTAG_INTLIST) {
            for (uint32_t j = 0; j < v.len; j++) {
                XStr s = xsh_int_to_xstr(ctx, v.as.ilist[j], 1);
                if (*out_len + 2 > *out_cap) {
                    *out_cap *= 2;
                    *out_vec = (char **)realloc(*out_vec, (size_t)*out_cap * sizeof(char *));
                }
                char *cs = (char *)malloc(s.len + 1);
                memcpy(cs, s.ptr, s.len);
                cs[s.len] = '\0';
                (*out_vec)[(*out_len)++] = cs;
            }
        } else {
            XStr s = xsh_val_to_xstr(ctx, v);
            if (*out_len + 2 > *out_cap) {
                *out_cap *= 2;
                *out_vec = (char **)realloc(*out_vec, (size_t)*out_cap * sizeof(char *));
            }
            char *cs = (char *)malloc(s.len + 1);
            if (s.len > 0) memcpy(cs, s.ptr, s.len);
            cs[s.len] = '\0';
            (*out_vec)[(*out_len)++] = cs;
        }
    }
}

static inline int xsh_pipe_cloexec(int fds[2]) {
    if (pipe(fds) != 0) return -1;
    fcntl(fds[0], F_SETFD, FD_CLOEXEC);
    fcntl(fds[1], F_SETFD, FD_CLOEXEC);
    return 0;
}

static inline int xsh_wait_exit_code(int status) {
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    if (WIFSIGNALED(status)) return 128 + WTERMSIG(status);
    return -1;
}

static inline XVal xsh_exec_external(XCtx *ctx, XVal head, int argc, const XVal *argv, uint8_t mode, XLoc loc) {
    XStr head_s = xsh_val_to_xstr(ctx, head);
    char *head_c = (char *)malloc(head_s.len + 1);
    if (head_s.len > 0) memcpy(head_c, head_s.ptr, head_s.len);
    head_c[head_s.len] = '\0';

    /* Auto-cd: bare single directory name in statement position */
    if (mode != XSH_MODE_CAPTURE && argc == 0) {
        char *found = xsh_search_path(head_c);
        if (!found) {
            struct stat st;
            if (stat(head_c, &st) == 0 && S_ISDIR(st.st_mode)) {
                xsh_change_dir(ctx, head_c, loc);
                free(head_c);
                return xval_void();
            }
        } else {
            free(found);
        }
    }

    char *full = xsh_search_path(head_c);
    if (!full) {
        XVal err = xval_error(ctx, loc, "could not find %s in PATH", head_c);
        free(head_c);
        return xsh_set_pending_err(ctx, err);
    }

    int cap = 16 + argc;
    int vec_len = 0;
    char **vec = (char **)malloc((size_t)cap * sizeof(char *));
    vec[vec_len++] = full;
    xsh_flatten_cmd_words(ctx, argc, argv, &vec, &vec_len, &cap);
    vec[vec_len] = NULL;
    free(head_c);

    if (mode == XSH_MODE_SCRIPT) {
        fflush(stdout);
        fflush(stderr);
        pid_t pid = fork();
        if (pid < 0) {
            int e = errno;
            for (int i = 0; i < vec_len; i++) free(vec[i]);
            free(vec);
            return xsh_set_pending_err(ctx, xval_error(ctx, loc, "fork: %s", strerror(e)));
        }
        if (pid == 0) {
            signal(SIGPIPE, SIG_DFL);
            execv(vec[0], vec);
            _exit(127);
        }
        int status = 0;
        while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
        int code = xsh_wait_exit_code(status);
        xsh_set_last_exit_code(code);
        for (int i = 0; i < vec_len; i++) free(vec[i]);
        free(vec);
        return xval_void();
    }

    /* ModeCapture */
    int out_p[2], err_p[2];
    if (xsh_pipe_cloexec(out_p) != 0 || xsh_pipe_cloexec(err_p) != 0) {
        for (int i = 0; i < vec_len; i++) free(vec[i]);
        free(vec);
        return xsh_set_pending_err(ctx, xval_error(ctx, loc, "pipe failed: %s", strerror(errno)));
    }
    pid_t pid = fork();
    if (pid < 0) {
        close(out_p[0]); close(out_p[1]);
        close(err_p[0]); close(err_p[1]);
        for (int i = 0; i < vec_len; i++) free(vec[i]);
        free(vec);
        return xsh_set_pending_err(ctx, xval_error(ctx, loc, "fork: %s", strerror(errno)));
    }
    if (pid == 0) {
        signal(SIGPIPE, SIG_DFL);
        setpgid(0, 0);
        int devnull = open("/dev/null", O_RDONLY);
        if (devnull >= 0) {
            dup2(devnull, STDIN_FILENO);
            close(devnull);
        }
        dup2(out_p[1], STDOUT_FILENO);
        dup2(err_p[1], STDERR_FILENO);
        close(out_p[0]); close(out_p[1]);
        close(err_p[0]); close(err_p[1]);
        execv(vec[0], vec);
        _exit(127);
    }
    close(out_p[1]);
    close(err_p[1]);
    for (int i = 0; i < vec_len; i++) free(vec[i]);
    free(vec);

    size_t out_cap = 1024, out_len = 0;
    char *out_buf = (char *)malloc(out_cap);
    size_t err_cap = 1024, err_len = 0;
    char *err_buf = (char *)malloc(err_cap);

    struct pollfd pfds[2];
    pfds[0].fd = out_p[0];
    pfds[0].events = POLLIN;
    pfds[1].fd = err_p[0];
    pfds[1].events = POLLIN;
    int open_fds = 2;

    while (open_fds > 0) {
        int pr = poll(pfds, 2, -1);
        if (pr < 0 && errno == EINTR) continue;
        if (pr < 0) break;
        for (int k = 0; k < 2; k++) {
            if (pfds[k].fd < 0) continue;
            if (pfds[k].revents & (POLLIN | POLLHUP)) {
                char tmp[4096];
                ssize_t nr = read(pfds[k].fd, tmp, sizeof(tmp));
                if (nr > 0) {
                    if (k == 0) {
                        if (out_len + (size_t)nr > out_cap) {
                            while (out_len + (size_t)nr > out_cap) out_cap *= 2;
                            out_buf = (char *)realloc(out_buf, out_cap);
                        }
                        memcpy(out_buf + out_len, tmp, (size_t)nr);
                        out_len += (size_t)nr;
                    } else {
                        if (err_len + (size_t)nr > err_cap) {
                            while (err_len + (size_t)nr > err_cap) err_cap *= 2;
                            err_buf = (char *)realloc(err_buf, err_cap);
                        }
                        memcpy(err_buf + err_len, tmp, (size_t)nr);
                        err_len += (size_t)nr;
                    }
                } else if (nr == 0 || (nr < 0 && errno != EINTR)) {
                    close(pfds[k].fd);
                    pfds[k].fd = -1;
                    open_fds--;
                }
            } else if (pfds[k].revents & (POLLERR | POLLNVAL)) {
                close(pfds[k].fd);
                pfds[k].fd = -1;
                open_fds--;
            }
        }
    }
    if (pfds[0].fd >= 0) close(pfds[0].fd);
    if (pfds[1].fd >= 0) close(pfds[1].fd);

    int status = 0;
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    int code = xsh_wait_exit_code(status);
    xsh_set_last_exit_code(code);

    XVal *trip = (XVal *)xarena_alloc(&ctx->arena, 3 * sizeof(XVal));
    trip[0] = xval_intstr_arena(ctx, code);
    trip[1] = xval_str_arena(ctx, out_buf, out_len);
    trip[2] = xval_str_arena(ctx, err_buf, err_len);
    free(out_buf);
    free(err_buf);
    return xval_from_xlist((XList){trip, 3});
}

static inline const char *xsh_find_guardian(void) {
    const char *env_g = getenv("XSH_GUARDIAN_PATH");
    if (env_g && env_g[0] && xsh_is_exec_file(env_g)) return env_g;
    static char gpath[PATH_MAX];
    char exe[PATH_MAX];
    bool have_exe = false;
#ifdef __APPLE__
    uint32_t sz = sizeof(exe);
    if (_NSGetExecutablePath(exe, &sz) == 0) have_exe = true;
#elif defined(__linux__)
    ssize_t rl = readlink("/proc/self/exe", exe, sizeof(exe) - 1);
    if (rl > 0) { exe[rl] = '\0'; have_exe = true; }
#endif
    if (have_exe) {
        char *dir = dirname(exe);
        snprintf(gpath, sizeof(gpath), "%s/xshguardian", dir);
        if (xsh_is_exec_file(gpath)) return gpath;
    }
    char *p = xsh_search_path("xshguardian");
    if (p) {
        snprintf(gpath, sizeof(gpath), "%s", p);
        free(p);
        return gpath;
    }
    return "xshguardian";
}

static inline XVal xsh_run_builtin(XCtx *ctx, int argc, const XVal *argv, XLoc loc) {
    if (argc < 1) xsh_raise(ctx, loc, "run expects at least 1 argument(s), got 0");
    XStr head_s = xsh_val_to_xstr(ctx, argv[0]);
    char *head_c = (char *)malloc(head_s.len + 1);
    memcpy(head_c, head_s.ptr, head_s.len);
    head_c[head_s.len] = '\0';
    char *full = xsh_search_path(head_c);
    if (!full) {
        XVal err = xval_error(ctx, loc, "could not find %s in PATH", head_c);
        free(head_c);
        return xsh_set_pending_err(ctx, err);
    }
    free(head_c);

    const char *g = xsh_find_guardian();
    int cap = 16 + argc;
    int vec_len = 0;
    char **vec = (char **)malloc((size_t)cap * sizeof(char *));
    vec[vec_len++] = strdup(g);
    vec[vec_len++] = strdup("interactive");
    vec[vec_len++] = full;
    xsh_flatten_cmd_words(ctx, argc - 1, argv + 1, &vec, &vec_len, &cap);
    vec[vec_len] = NULL;

    fflush(stdout);
    fflush(stderr);
    pid_t pid = fork();
    if (pid < 0) {
        int e = errno;
        for (int i = 0; i < vec_len; i++) free(vec[i]);
        free(vec);
        return xsh_set_pending_err(ctx, xval_error(ctx, loc, "fork: %s", strerror(e)));
    }
    if (pid == 0) {
        signal(SIGPIPE, SIG_DFL);
        execvp(vec[0], vec);
        _exit(127);
    }
    int status = 0;
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    int code = xsh_wait_exit_code(status);
    for (int i = 0; i < vec_len; i++) free(vec[i]);
    free(vec);
    xsh_set_last_exit_code(code);
    if (code == 130) {
        xsh_raise(ctx, loc, "interrupted");
    }
    return xval_void();
}

/* =========================================================================
 * Background Jobs
 * ========================================================================= */

typedef struct XJob {
    int id;
    pid_t pid;
    char *command;
    pthread_mutex_t mu;
    pthread_cond_t cond;
    char *out_buf;
    size_t out_len;
    size_t out_cap;
    char *err_buf;
    size_t err_len;
    size_t err_cap;
    int out_fd;
    int err_fd;
    char state[16]; /* "running", "stopped", "done" */
    int exit_code;
    bool reaped;
} XJob;

static pthread_mutex_t g_jobs_mu = PTHREAD_MUTEX_INITIALIZER;
static XJob **g_jobs = NULL;
static size_t g_jobs_len = 0;
static size_t g_jobs_cap = 0;
static int g_next_job_id = 1;

static inline void *xsh_job_pump_thread(void *arg) {
    void **pair = (void **)arg;
    XJob *j = (XJob *)pair[0];
    int is_err = (int)(intptr_t)pair[1];
    free(pair);
    int fd = is_err ? j->err_fd : j->out_fd;
    char buf[4096];
    for (;;) {
        ssize_t n = read(fd, buf, sizeof(buf));
        if (n > 0) {
            pthread_mutex_lock(&j->mu);
            char **b = is_err ? &j->err_buf : &j->out_buf;
            size_t *len = is_err ? &j->err_len : &j->out_len;
            size_t *cap = is_err ? &j->err_cap : &j->out_cap;
            if (*len + (size_t)n > *cap) {
                while (*len + (size_t)n > *cap) *cap = (*cap ? *cap * 2 : 4096);
                *b = (char *)realloc(*b, *cap);
            }
            memcpy(*b + *len, buf, (size_t)n);
            *len += (size_t)n;
            pthread_cond_broadcast(&j->cond);
            pthread_mutex_unlock(&j->mu);
        } else if (n == 0 || errno != EINTR) {
            break;
        }
    }
    close(fd);
    return NULL;
}

typedef struct {
    XJob *job;
    pthread_t out_thr;
    pthread_t err_thr;
} XJobWaitArg;

static inline void *xsh_job_reap_thread(void *arg) {
    XJobWaitArg *wa = (XJobWaitArg *)arg;
    XJob *j = wa->job;
    pthread_join(wa->out_thr, NULL);
    pthread_join(wa->err_thr, NULL);
    int status = 0;
    while (waitpid(j->pid, &status, 0) < 0 && errno == EINTR) {}
    int code = xsh_wait_exit_code(status);
    pthread_mutex_lock(&j->mu);
    j->exit_code = code;
    snprintf(j->state, sizeof(j->state), "done");
    j->reaped = true;
    pthread_cond_broadcast(&j->cond);
    pthread_mutex_unlock(&j->mu);
    free(wa);
    return NULL;
}

static inline XVal xsh_job_handle(XCtx *ctx, XJob *j) {
    pthread_mutex_lock(&j->mu);
    char st[16];
    snprintf(st, sizeof(st), "%s", j->state);
    pthread_mutex_unlock(&j->mu);
    XVal *items = (XVal *)xarena_alloc(&ctx->arena, 4 * sizeof(XVal));
    items[0] = xval_intstr_arena(ctx, j->id);
    items[1] = xval_intstr_arena(ctx, (int64_t)j->pid);
    items[2] = xval_str_arena(ctx, j->command, strlen(j->command));
    items[3] = xval_str_arena(ctx, st, strlen(st));
    return xval_from_xlist((XList){items, 4});
}

static inline XJob *xsh_lookup_job(int id) {
    pthread_mutex_lock(&g_jobs_mu);
    for (size_t i = 0; i < g_jobs_len; i++) {
        if (g_jobs[i]->id == id) {
            XJob *j = g_jobs[i];
            pthread_mutex_unlock(&g_jobs_mu);
            return j;
        }
    }
    pthread_mutex_unlock(&g_jobs_mu);
    return NULL;
}

static inline XJob *xsh_job_from_handle(XCtx *ctx, XVal handle, XLoc loc) {
    if ((handle.tag != XTAG_LIST && handle.tag != XTAG_INTLIST) || handle.len == 0) {
        xsh_raise(ctx, loc, "expected a job handle (as returned by background/jobs)");
    }
    XVal first = (handle.tag == XTAG_INTLIST) ? xval_int(handle.as.ilist[0]) : handle.as.list[0];
    int64_t id = xsh_val_to_int64(ctx, first, loc, "job id");
    XJob *j = xsh_lookup_job((int)id);
    if (!j) xsh_raise(ctx, loc, "no such job: %lld", (long long)id);
    return j;
}

static inline XVal xsh_background_builtin(XCtx *ctx, int argc, const XVal *argv, XLoc loc) {
    if (argc < 1) xsh_raise(ctx, loc, "background expects at least 1 argument(s), got 0");
    XStr head_s = xsh_val_to_xstr(ctx, argv[0]);
    char *head_c = (char *)malloc(head_s.len + 1);
    memcpy(head_c, head_s.ptr, head_s.len);
    head_c[head_s.len] = '\0';
    char *full = xsh_search_path(head_c);
    if (!full) {
        free(head_c);
        xsh_raise(ctx, loc, "could not find %s in PATH", head_s.ptr);
    }
    free(head_c);

    int cap = 16 + argc;
    int vec_len = 0;
    char **vec = (char **)malloc((size_t)cap * sizeof(char *));
    vec[vec_len++] = full;
    xsh_flatten_cmd_words(ctx, argc - 1, argv + 1, &vec, &vec_len, &cap);
    vec[vec_len] = NULL;

    int out_p[2], err_p[2];
    if (xsh_pipe_cloexec(out_p) != 0 || xsh_pipe_cloexec(err_p) != 0) {
        for (int i = 0; i < vec_len; i++) free(vec[i]);
        free(vec);
        xsh_raise(ctx, loc, "background: pipe failed");
    }
    pid_t pid = fork();
    if (pid < 0) {
        close(out_p[0]); close(out_p[1]);
        close(err_p[0]); close(err_p[1]);
        for (int i = 0; i < vec_len; i++) free(vec[i]);
        free(vec);
        xsh_raise(ctx, loc, "background: fork failed");
    }
    if (pid == 0) {
        signal(SIGPIPE, SIG_DFL);
        setpgid(0, 0);
        int devnull = open("/dev/null", O_RDONLY);
        if (devnull >= 0) { dup2(devnull, STDIN_FILENO); close(devnull); }
        dup2(out_p[1], STDOUT_FILENO);
        dup2(err_p[1], STDERR_FILENO);
        close(out_p[0]); close(out_p[1]);
        close(err_p[0]); close(err_p[1]);
        execv(vec[0], vec);
        _exit(127);
    }
    setpgid(pid, pid);
    close(out_p[1]);
    close(err_p[1]);

    size_t cmd_tot = 0;
    for (int i = 0; i < vec_len; i++) cmd_tot += strlen(vec[i]) + 1;
    char *cmd_str = (char *)malloc(cmd_tot + 1);
    cmd_str[0] = '\0';
    for (int i = 0; i < vec_len; i++) {
        if (i > 0) strcat(cmd_str, " ");
        strcat(cmd_str, vec[i]);
        free(vec[i]);
    }
    free(vec);

    XJob *j = (XJob *)calloc(1, sizeof(XJob));
    j->pid = pid;
    j->command = cmd_str;
    pthread_mutex_init(&j->mu, NULL);
    pthread_cond_init(&j->cond, NULL);
    j->out_fd = out_p[0];
    j->err_fd = err_p[0];
    snprintf(j->state, sizeof(j->state), "running");

    pthread_mutex_lock(&g_jobs_mu);
    j->id = g_next_job_id++;
    if (g_jobs_len == g_jobs_cap) {
        g_jobs_cap = g_jobs_cap ? g_jobs_cap * 2 : 16;
        g_jobs = (XJob **)realloc(g_jobs, g_jobs_cap * sizeof(XJob *));
    }
    g_jobs[g_jobs_len++] = j;
    pthread_mutex_unlock(&g_jobs_mu);

    XJobWaitArg *wa = (XJobWaitArg *)malloc(sizeof(XJobWaitArg));
    wa->job = j;
    void **p0 = (void **)malloc(2 * sizeof(void *));
    p0[0] = j; p0[1] = (void *)(intptr_t)0;
    void **p1 = (void **)malloc(2 * sizeof(void *));
    p1[0] = j; p1[1] = (void *)(intptr_t)1;
    pthread_create(&wa->out_thr, NULL, xsh_job_pump_thread, p0);
    pthread_create(&wa->err_thr, NULL, xsh_job_pump_thread, p1);
    pthread_t reaper;
    pthread_create(&reaper, NULL, xsh_job_reap_thread, wa);
    pthread_detach(reaper);

    return xsh_job_handle(ctx, j);
}

static inline XList xsh_jobs_builtin(XCtx *ctx) {
    pthread_mutex_lock(&g_jobs_mu);
    size_t n = g_jobs_len;
    XJob **snap = (XJob **)malloc((n + 1) * sizeof(XJob *));
    if (n > 0) memcpy(snap, g_jobs, n * sizeof(XJob *));
    pthread_mutex_unlock(&g_jobs_mu);
    XVal *items = (XVal *)xarena_alloc(&ctx->arena, n * sizeof(XVal));
    for (size_t i = 0; i < n; i++) items[i] = xsh_job_handle(ctx, snap[i]);
    free(snap);
    return (XList){items, (uint32_t)n};
}

static inline XList xsh_wait_builtin(XCtx *ctx, XVal handle, XLoc loc) {
    XJob *j = xsh_job_from_handle(ctx, handle, loc);
    pthread_mutex_lock(&j->mu);
    while (!j->reaped) pthread_cond_wait(&j->cond, &j->mu);
    int code = j->exit_code;
    XVal *trip = (XVal *)xarena_alloc(&ctx->arena, 3 * sizeof(XVal));
    trip[0] = xval_intstr_arena(ctx, code);
    trip[1] = xval_str_arena(ctx, j->out_buf ? j->out_buf : "", j->out_len);
    trip[2] = xval_str_arena(ctx, j->err_buf ? j->err_buf : "", j->err_len);
    pthread_mutex_unlock(&j->mu);
    xsh_set_last_exit_code(code);
    return (XList){trip, 3};
}

static inline void xsh_follow_stream(XJob *j, bool is_err, FILE *dest) {
    size_t cursor = 0;
    for (;;) {
        pthread_mutex_lock(&j->mu);
        for (;;) {
            size_t len = is_err ? j->err_len : j->out_len;
            if (len > cursor || strcmp(j->state, "running") != 0) break;
            pthread_cond_wait(&j->cond, &j->mu);
        }
        const char *buf = is_err ? j->err_buf : j->out_buf;
        size_t len = is_err ? j->err_len : j->out_len;
        size_t avail = len - cursor;
        char *chunk = NULL;
        if (avail > 0) {
            chunk = (char *)malloc(avail);
            memcpy(chunk, buf + cursor, avail);
            cursor = len;
        }
        bool ended = strcmp(j->state, "running") != 0;
        pthread_mutex_unlock(&j->mu);
        if (chunk) {
            fwrite(chunk, 1, avail, dest);
            fflush(dest);
            free(chunk);
        }
        if (ended) break;
    }
}

static inline void xsh_follow_builtin(XCtx *ctx, XVal handle, XLoc loc) {
    XJob *j = xsh_job_from_handle(ctx, handle, loc);
    xsh_follow_stream(j, false, stdout);
    xsh_follow_stream(j, true, stderr);
}

static inline void xsh_signal_job(XCtx *ctx, XVal handle, const char *sig_name, XLoc loc) {
    XJob *j = xsh_job_from_handle(ctx, handle, loc);
    pthread_mutex_lock(&j->mu);
    bool done = j->reaped;
    pid_t pid = j->pid;
    pthread_mutex_unlock(&j->mu);
    if (done) {
        if (strcmp(sig_name, "fg") == 0) return;
        xsh_raise(ctx, loc, "%s: job %d has already finished", sig_name, j->id);
    }
    int sig = SIGTERM;
    if (strcmp(sig_name, "kill") == 0) sig = SIGKILL;
    else if (strcmp(sig_name, "stop") == 0) sig = SIGSTOP;
    else if (strcmp(sig_name, "cont") == 0 || strcmp(sig_name, "bg") == 0 || strcmp(sig_name, "fg") == 0) sig = SIGCONT;
    if (kill(-pid, sig) != 0 && errno == ESRCH) {
        kill(pid, sig);
    }
    if (strcmp(sig_name, "stop") == 0) {
        pthread_mutex_lock(&j->mu);
        if (!j->reaped) snprintf(j->state, sizeof(j->state), "stopped");
        pthread_cond_broadcast(&j->cond);
        pthread_mutex_unlock(&j->mu);
    } else if (strcmp(sig_name, "cont") == 0 || strcmp(sig_name, "bg") == 0 || strcmp(sig_name, "fg") == 0) {
        pthread_mutex_lock(&j->mu);
        if (!j->reaped) snprintf(j->state, sizeof(j->state), "running");
        pthread_cond_broadcast(&j->cond);
        pthread_mutex_unlock(&j->mu);
    }
}

/* =========================================================================
 * Multi-Stage Concurrent Pipe Engine
 * ========================================================================= */

typedef enum {
    XPIPE_EXT = 0,
    XPIPE_LAMBDA,
    XPIPE_EACH_LINE,
    XPIPE_EACH_RECORD,
    XPIPE_EACH_CHUNK,
    XPIPE_SLURP,
    XPIPE_JOB
} XPipeKind;

typedef struct {
    XPipeKind kind;
    XLoc loc;
    uint8_t dispos; /* 0=inherit, 1=merge, 2=mute */
    int cmd_argc;
    const XVal *cmd_argv;
    XClosure *lambda;
    XStr delim;
    int chunk_size;
    XVal job_handle;
} XPipeStageDesc;

typedef struct {
    const XPipeStageDesc *desc;
    int in_fd;
    int out_fd;
    bool is_first;
    bool capture_out;
    char **cap_buf;
    size_t *cap_len;
    int exit_code;
    bool has_err;
    char err_msg[512];
} XPipeThreadArg;

static inline bool xsh_write_all_fd(int fd, const char *buf, size_t len) {
    size_t off = 0;
    while (off < len) {
        ssize_t nw = write(fd, buf + off, len - off);
        if (nw > 0) {
            off += (size_t)nw;
        } else if (nw < 0 && errno == EINTR) {
            continue;
        } else {
            return false;
        }
    }
    return true;
}

static inline void xsh_split_incomplete_rune(const char *b, size_t len, size_t *complete_len) {
    for (size_t back = 1; back <= 4 && back <= len; back++) {
        size_t i = len - back;
        unsigned char c = (unsigned char)b[i];
        if (c < 0x80u) {
            *complete_len = len;
            return;
        }
        if ((c & 0xC0u) == 0xC0u) {
            size_t need = 0;
            if ((c & 0xE0u) == 0xC0u) need = 2;
            else if ((c & 0xF0u) == 0xE0u) need = 3;
            else if ((c & 0xF8u) == 0xF0u) need = 4;
            else {
                *complete_len = len;
                return;
            }
            if (back < need) {
                *complete_len = i;
                return;
            }
            *complete_len = len;
            return;
        }
    }
    *complete_len = len;
}

static inline size_t xsh_complete_frame_size(const char *b, size_t size) {
    size_t comp = 0;
    xsh_split_incomplete_rune(b, size, &comp);
    if (comp > 0) return comp;
    unsigned char c = (unsigned char)b[0];
    size_t rlen = 1;
    if ((c & 0xE0u) == 0xC0u) rlen = 2;
    else if ((c & 0xF0u) == 0xE0u) rlen = 3;
    else if ((c & 0xF8u) == 0xF0u) rlen = 4;
    return rlen <= size ? rlen : 0;
}

static inline bool xsh_pipe_emit_val(XCtx *ctx, XPipeThreadArg *ta, XVal res) {
    if (ctx->pending_err) {
        snprintf(ta->err_msg, sizeof(ta->err_msg), "%s", ctx->pending_err->msg ? ctx->pending_err->msg : "error");
        ctx->pending_err = NULL;
        ta->has_err = true;
        return false;
    }
    if (res.tag == XTAG_VOID) return true;
    if (res.tag == XTAG_ERROR) {
        snprintf(ta->err_msg, sizeof(ta->err_msg), "function stage returned an error value: %s",
                 (res.as.err && res.as.err->msg) ? res.as.err->msg : "");
        ta->has_err = true;
        return false;
    }
    if (res.tag != XTAG_STR && res.tag != XTAG_SYM && res.tag != XTAG_INT && res.tag != XTAG_FLOAT) {
        snprintf(ta->err_msg, sizeof(ta->err_msg), "function stage returned a %s, expected string", xsh_typeof_cstr(res));
        ta->has_err = true;
        return false;
    }
    XStr s = xsh_val_to_xstr(ctx, res);
    if (ta->capture_out) {
        size_t nl = *ta->cap_len + s.len;
        *ta->cap_buf = (char *)realloc(*ta->cap_buf, nl + 1);
        if (s.len > 0) memcpy(*ta->cap_buf + *ta->cap_len, s.ptr, s.len);
        (*ta->cap_buf)[nl] = '\0';
        *ta->cap_len = nl;
        return true;
    }
    if (!xsh_write_all_fd(ta->out_fd, s.ptr, s.len)) {
        if (errno == EPIPE) return false; /* downstream closed cleanly */
        snprintf(ta->err_msg, sizeof(ta->err_msg), "pipe write error: %s", strerror(errno));
        ta->has_err = true;
        return false;
    }
    return true;
}

static inline void *xsh_pipe_stage_thread(void *arg) {
    XPipeThreadArg *ta = (XPipeThreadArg *)arg;
    const XPipeStageDesc *d = ta->desc;
    XCtx tctx;
    xsh_ctx_init(&tctx);

    jmp_buf jb;
    tctx.raise_jmp = &jb;
    if (setjmp(jb) != 0) {
        ta->has_err = true;
        snprintf(ta->err_msg, sizeof(ta->err_msg), "%s", tctx.raise_msg ? tctx.raise_msg : "runtime error");
        goto cleanup;
    }

    if (d->kind == XPIPE_EXT) {
        if (d->cmd_argc == 0) {
            ta->has_err = true;
            snprintf(ta->err_msg, sizeof(ta->err_msg), "external pipe stage is empty");
            goto cleanup;
        }
        int cap = 16 + d->cmd_argc;
        int vec_len = 0;
        char **vec = (char **)malloc((size_t)cap * sizeof(char *));
        XStr h0 = xsh_val_to_xstr(&tctx, d->cmd_argv[0]);
        char *hc = (char *)malloc(h0.len + 1);
        memcpy(hc, h0.ptr, h0.len);
        hc[h0.len] = '\0';
        char *full = xsh_search_path(hc);
        if (!full) {
            ta->has_err = true;
            snprintf(ta->err_msg, sizeof(ta->err_msg), "external pipe stage could not find command \"%s\" in PATH", hc);
            free(hc);
            free(vec);
            goto cleanup;
        }
        free(hc);
        vec[vec_len++] = full;
        xsh_flatten_cmd_words(&tctx, d->cmd_argc - 1, d->cmd_argv + 1, &vec, &vec_len, &cap);
        vec[vec_len] = NULL;

        int cap_pipe[2] = {-1, -1};
        if (ta->capture_out && xsh_pipe_cloexec(cap_pipe) != 0) {
            ta->has_err = true;
            snprintf(ta->err_msg, sizeof(ta->err_msg), "pipe failed");
            for (int i = 0; i < vec_len; i++) free(vec[i]);
            free(vec);
            goto cleanup;
        }

        pid_t pid = fork();
        if (pid < 0) {
            if (ta->capture_out) { close(cap_pipe[0]); close(cap_pipe[1]); }
            ta->has_err = true;
            snprintf(ta->err_msg, sizeof(ta->err_msg), "fork failed");
            for (int i = 0; i < vec_len; i++) free(vec[i]);
            free(vec);
            goto cleanup;
        }
        if (pid == 0) {
            signal(SIGPIPE, SIG_DFL);
            if (ta->in_fd >= 0) dup2(ta->in_fd, STDIN_FILENO);
            else {
                int dn = open("/dev/null", O_RDONLY);
                if (dn >= 0) { dup2(dn, STDIN_FILENO); close(dn); }
            }
            int dest_out = ta->capture_out ? cap_pipe[1] : ta->out_fd;
            dup2(dest_out, STDOUT_FILENO);
            if (d->dispos == 1) dup2(dest_out, STDERR_FILENO);
            else if (d->dispos == 2) {
                int dn = open("/dev/null", O_WRONLY);
                if (dn >= 0) { dup2(dn, STDERR_FILENO); close(dn); }
            }
            if (ta->in_fd >= 0) close(ta->in_fd);
            if (ta->out_fd > STDERR_FILENO) close(ta->out_fd);
            if (ta->capture_out) { close(cap_pipe[0]); close(cap_pipe[1]); }
            execv(vec[0], vec);
            _exit(127);
        }
        for (int i = 0; i < vec_len; i++) free(vec[i]);
        free(vec);
        /* Close our copies of the pipe fds immediately so EOF / EPIPE works */
        if (ta->in_fd >= 0) { close(ta->in_fd); ta->in_fd = -1; }
        if (ta->out_fd > STDERR_FILENO) { close(ta->out_fd); ta->out_fd = -1; }

        if (ta->capture_out) {
            close(cap_pipe[1]);
            size_t bcap = 4096, blen = 0;
            char *bbuf = (char *)malloc(bcap);
            for (;;) {
                char tmp[4096];
                ssize_t nr = read(cap_pipe[0], tmp, sizeof(tmp));
                if (nr > 0) {
                    if (blen + (size_t)nr > bcap) {
                        while (blen + (size_t)nr > bcap) bcap *= 2;
                        bbuf = (char *)realloc(bbuf, bcap);
                    }
                    memcpy(bbuf + blen, tmp, (size_t)nr);
                    blen += (size_t)nr;
                } else if (nr == 0 || errno != EINTR) {
                    break;
                }
            }
            close(cap_pipe[0]);
            bbuf[blen] = '\0';
            *ta->cap_buf = bbuf;
            *ta->cap_len = blen;
        }
        int status = 0;
        while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
        ta->exit_code = xsh_wait_exit_code(status);
        goto cleanup;
    }

    if (d->kind == XPIPE_JOB) {
        XJob *j = xsh_job_from_handle(&tctx, d->job_handle, d->loc);
        size_t cursor = 0;
        for (;;) {
            pthread_mutex_lock(&j->mu);
            while (j->out_len == cursor && strcmp(j->state, "running") == 0) {
                pthread_cond_wait(&j->cond, &j->mu);
            }
            size_t avail = j->out_len - cursor;
            char *chunk = NULL;
            if (avail > 0) {
                chunk = (char *)malloc(avail);
                memcpy(chunk, j->out_buf + cursor, avail);
                cursor = j->out_len;
            }
            bool ended = strcmp(j->state, "running") != 0;
            pthread_mutex_unlock(&j->mu);
            if (chunk) {
                bool ok = true;
                if (ta->capture_out) {
                    size_t nl = *ta->cap_len + avail;
                    *ta->cap_buf = (char *)realloc(*ta->cap_buf, nl + 1);
                    memcpy(*ta->cap_buf + *ta->cap_len, chunk, avail);
                    (*ta->cap_buf)[nl] = '\0';
                    *ta->cap_len = nl;
                } else {
                    ok = xsh_write_all_fd(ta->out_fd, chunk, avail);
                }
                free(chunk);
                if (!ok) break;
            }
            if (ended) break;
        }
        goto cleanup;
    }

    /* Function / framed lambda stages */
    XClosure *cl = d->lambda;
    if (!cl) {
        ta->has_err = true;
        snprintf(ta->err_msg, sizeof(ta->err_msg), "pipe stage missing lambda");
        goto cleanup;
    }

    if (d->kind == XPIPE_LAMBDA && cl->arity == 0 && ta->is_first) {
        XVal res = cl->fn(&tctx, cl, XSH_MODE_CAPTURE, 0, NULL);
        xsh_pipe_emit_val(&tctx, ta, res);
        goto cleanup;
    }
    if (cl->arity != 1) {
        ta->has_err = true;
        snprintf(ta->err_msg, sizeof(ta->err_msg), "function stage expects 1 parameter, got %d", cl->arity);
        goto cleanup;
    }

    if (d->kind == XPIPE_LAMBDA) {
        char buf[4096];
        char *carry = NULL;
        size_t carry_len = 0;
        for (;;) {
            ssize_t nr = (ta->in_fd >= 0) ? read(ta->in_fd, buf, sizeof(buf)) : 0;
            if (nr < 0 && errno == EINTR) continue;
            if (nr > 0) {
                size_t total = carry_len + (size_t)nr;
                char *data = (char *)malloc(total);
                if (carry_len > 0) memcpy(data, carry, carry_len);
                memcpy(data + carry_len, buf, (size_t)nr);
                size_t comp = 0;
                xsh_split_incomplete_rune(data, total, &comp);
                free(carry);
                carry_len = total - comp;
                if (carry_len > 0) {
                    carry = (char *)malloc(carry_len);
                    memcpy(carry, data + comp, carry_len);
                } else {
                    carry = NULL;
                }
                if (comp > 0) {
                    XArenaMark mk = xarena_mark(&tctx.arena);
                    XVal arg = xval_str_arena(&tctx, data, comp);
                    arg.flags |= XVAL_FLAG_BARRIER;
                    XVal res = cl->fn(&tctx, cl, XSH_MODE_CAPTURE, 1, &arg);
                    bool cont = xsh_pipe_emit_val(&tctx, ta, res);
                    xarena_rewind(&tctx.arena, mk);
                    if (!cont) { free(data); break; }
                }
                free(data);
            } else {
                if (carry_len > 0) {
                    XArenaMark mk = xarena_mark(&tctx.arena);
                    XVal arg = xval_str_arena(&tctx, carry, carry_len);
                    arg.flags |= XVAL_FLAG_BARRIER;
                    XVal res = cl->fn(&tctx, cl, XSH_MODE_CAPTURE, 1, &arg);
                    xsh_pipe_emit_val(&tctx, ta, res);
                    xarena_rewind(&tctx.arena, mk);
                }
                break;
            }
        }
        free(carry);
        goto cleanup;
    }

    if (d->kind == XPIPE_SLURP) {
        size_t bcap = 4096, blen = 0;
        char *bbuf = (char *)malloc(bcap);
        for (;;) {
            char tmp[4096];
            ssize_t nr = (ta->in_fd >= 0) ? read(ta->in_fd, tmp, sizeof(tmp)) : 0;
            if (nr < 0 && errno == EINTR) continue;
            if (nr > 0) {
                if (blen + (size_t)nr > bcap) {
                    while (blen + (size_t)nr > bcap) bcap *= 2;
                    bbuf = (char *)realloc(bbuf, bcap);
                }
                memcpy(bbuf + blen, tmp, (size_t)nr);
                blen += (size_t)nr;
            } else {
                break;
            }
        }
        XVal arg = xval_str_arena(&tctx, bbuf, blen);
        free(bbuf);
        arg.flags |= XVAL_FLAG_BARRIER;
        XVal res = cl->fn(&tctx, cl, XSH_MODE_CAPTURE, 1, &arg);
        xsh_pipe_emit_val(&tctx, ta, res);
        goto cleanup;
    }

    if (d->kind == XPIPE_EACH_LINE || d->kind == XPIPE_EACH_RECORD) {
        const char *delim = d->delim.ptr ? d->delim.ptr : "\n";
        size_t dlen = d->delim.len ? d->delim.len : 1;
        bool trim_cr = (d->kind == XPIPE_EACH_LINE);
        size_t pcap = 4096, plen = 0;
        char *pending = (char *)malloc(pcap);
        for (;;) {
            char tmp[4096];
            ssize_t nr = (ta->in_fd >= 0) ? read(ta->in_fd, tmp, sizeof(tmp)) : 0;
            if (nr < 0 && errno == EINTR) continue;
            if (nr > 0) {
                if (plen + (size_t)nr > pcap) {
                    while (plen + (size_t)nr > pcap) pcap *= 2;
                    pending = (char *)realloc(pending, pcap);
                }
                memcpy(pending + plen, tmp, (size_t)nr);
                plen += (size_t)nr;
                for (;;) {
                    char *found = NULL;
                    for (size_t i = 0; i + dlen <= plen; i++) {
                        if (memcmp(pending + i, delim, dlen) == 0) { found = pending + i; break; }
                    }
                    if (!found) break;
                    size_t flen = (size_t)(found - pending);
                    size_t emit_len = flen;
                    if (trim_cr && emit_len > 0 && pending[emit_len - 1] == '\r') emit_len--;
                    XArenaMark mk = xarena_mark(&tctx.arena);
                    XVal arg = xval_str_arena(&tctx, pending, emit_len);
                    arg.flags |= XVAL_FLAG_BARRIER;
                    XVal res = cl->fn(&tctx, cl, XSH_MODE_CAPTURE, 1, &arg);
                    bool cont = xsh_pipe_emit_val(&tctx, ta, res);
                    xarena_rewind(&tctx.arena, mk);
                    size_t consumed = flen + dlen;
                    memmove(pending, pending + consumed, plen - consumed);
                    plen -= consumed;
                    if (!cont) { free(pending); goto cleanup; }
                }
            } else {
                if (plen > 0) {
                    size_t emit_len = plen;
                    if (trim_cr && emit_len > 0 && pending[emit_len - 1] == '\r') emit_len--;
                    XArenaMark mk = xarena_mark(&tctx.arena);
                    XVal arg = xval_str_arena(&tctx, pending, emit_len);
                    arg.flags |= XVAL_FLAG_BARRIER;
                    XVal res = cl->fn(&tctx, cl, XSH_MODE_CAPTURE, 1, &arg);
                    xsh_pipe_emit_val(&tctx, ta, res);
                    xarena_rewind(&tctx.arena, mk);
                }
                break;
            }
        }
        free(pending);
        goto cleanup;
    }

    if (d->kind == XPIPE_EACH_CHUNK) {
        size_t csz = (size_t)(d->chunk_size > 0 ? d->chunk_size : 4096);
        size_t pcap = csz * 2 + 64, plen = 0;
        char *pending = (char *)malloc(pcap);
        for (;;) {
            char tmp[4096];
            ssize_t nr = (ta->in_fd >= 0) ? read(ta->in_fd, tmp, sizeof(tmp)) : 0;
            if (nr < 0 && errno == EINTR) continue;
            if (nr > 0) {
                if (plen + (size_t)nr > pcap) {
                    while (plen + (size_t)nr > pcap) pcap *= 2;
                    pending = (char *)realloc(pending, pcap);
                }
                memcpy(pending + plen, tmp, (size_t)nr);
                plen += (size_t)nr;
                while (plen >= csz) {
                    size_t cut = xsh_complete_frame_size(pending, csz);
                    if (cut == 0) break;
                    XArenaMark mk = xarena_mark(&tctx.arena);
                    XVal arg = xval_str_arena(&tctx, pending, cut);
                    arg.flags |= XVAL_FLAG_BARRIER;
                    XVal res = cl->fn(&tctx, cl, XSH_MODE_CAPTURE, 1, &arg);
                    bool cont = xsh_pipe_emit_val(&tctx, ta, res);
                    xarena_rewind(&tctx.arena, mk);
                    memmove(pending, pending + cut, plen - cut);
                    plen -= cut;
                    if (!cont) { free(pending); goto cleanup; }
                }
            } else {
                if (plen > 0) {
                    XArenaMark mk = xarena_mark(&tctx.arena);
                    XVal arg = xval_str_arena(&tctx, pending, plen);
                    arg.flags |= XVAL_FLAG_BARRIER;
                    XVal res = cl->fn(&tctx, cl, XSH_MODE_CAPTURE, 1, &arg);
                    xsh_pipe_emit_val(&tctx, ta, res);
                    xarena_rewind(&tctx.arena, mk);
                }
                break;
            }
        }
        free(pending);
        goto cleanup;
    }

cleanup:
    if (ta->in_fd >= 0) { close(ta->in_fd); ta->in_fd = -1; }
    if (ta->out_fd > STDERR_FILENO) { close(ta->out_fd); ta->out_fd = -1; }
    xsh_ctx_destroy(&tctx);
    return NULL;
}

static inline XVal xsh_run_pipe(XCtx *ctx, int n_stages, const XPipeStageDesc *stages, uint8_t mode, XLoc loc) {
    if (n_stages == 0) {
        return xsh_set_pending_err(ctx, xval_error(ctx, loc, "pipe requires at least one stage"));
    }
    bool capture = (mode == XSH_MODE_CAPTURE);
    int *in_fds = (int *)malloc((size_t)n_stages * sizeof(int));
    int *out_fds = (int *)malloc((size_t)n_stages * sizeof(int));
    in_fds[0] = -1;
    out_fds[n_stages - 1] = capture ? -1 : STDOUT_FILENO;
    for (int i = 0; i < n_stages - 1; i++) {
        int fds[2];
        if (xsh_pipe_cloexec(fds) != 0) {
            for (int k = 0; k < i; k++) {
                if (out_fds[k] > STDERR_FILENO) close(out_fds[k]);
                if (in_fds[k + 1] >= 0) close(in_fds[k + 1]);
            }
            free(in_fds); free(out_fds);
            return xsh_set_pending_err(ctx, xval_error(ctx, loc, "pipe allocation failed"));
        }
        out_fds[i] = fds[1];
        in_fds[i + 1] = fds[0];
    }

    char *cap_buf = capture ? (char *)calloc(1, 1) : NULL;
    size_t cap_len = 0;

    XPipeThreadArg *targs = (XPipeThreadArg *)calloc((size_t)n_stages, sizeof(XPipeThreadArg));
    pthread_t *thrs = (pthread_t *)malloc((size_t)n_stages * sizeof(pthread_t));
    for (int i = 0; i < n_stages; i++) {
        targs[i].desc = &stages[i];
        targs[i].in_fd = in_fds[i];
        targs[i].out_fd = out_fds[i];
        targs[i].is_first = (i == 0);
        targs[i].capture_out = capture && (i == n_stages - 1);
        targs[i].cap_buf = &cap_buf;
        targs[i].cap_len = &cap_len;
        pthread_create(&thrs[i], NULL, xsh_pipe_stage_thread, &targs[i]);
    }
    for (int i = 0; i < n_stages; i++) {
        pthread_join(thrs[i], NULL);
    }

    XVal err_res = xval_void();
    bool failed = false;
    for (int i = 0; i < n_stages; i++) {
        if (targs[i].has_err) {
            err_res = xval_error(ctx, stages[i].loc, "pipe stage %d failed: %s", i, targs[i].err_msg);
            failed = true;
            break;
        }
    }
    if (!failed) {
        xsh_set_last_exit_code(targs[n_stages - 1].exit_code);
    }
    free(in_fds); free(out_fds); free(targs); free(thrs);

    if (failed) {
        free(cap_buf);
        return xsh_set_pending_err(ctx, err_res);
    }
    if (capture) {
        XVal res = xval_str_arena(ctx, cap_buf ? cap_buf : "", cap_len);
        free(cap_buf);
        return res;
    }
    return xval_void();
}

/* =========================================================================
 * Type Checking & Dynamic Call Dispatch
 * ========================================================================= */

static inline bool xsh_matches_expected_type(const char *want, const char *got) {
    if (strcmp(got, "symbol") == 0) return true;
    if (strcmp(want, "symbol") == 0) return strcmp(got, "string") == 0;
    if (strcmp(want, "file") == 0 || strcmp(want, "directory") == 0 ||
        strcmp(want, "path") == 0 || strcmp(want, "executable") == 0) {
        return strcmp(got, "string") == 0;
    }
    return strcmp(want, got) == 0;
}

static inline bool xsh_check_type_sig(XCtx *ctx, const char *fname, int n_sig, const char **sig, int argc, const XVal *argv, XLoc loc, XVal *out_err) {
    if (n_sig <= 0) return true;
    const char **params = sig + 1;
    int plen = n_sig - 1;
    bool variadic = (plen > 0 && strcmp(params[plen - 1], "...") == 0);
    if (variadic) plen--;

    int required = 0;
    if (variadic) {
        required = plen - 1;
        if (required < 0) required = 0;
    } else {
        for (int i = 0; i < plen; i++) {
            size_t l = strlen(params[i]);
            if (l > 0 && params[i][l - 1] == '?') break;
            required++;
        }
    }
    if (argc < required || (!variadic && argc > plen)) {
        *out_err = xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to %s: received %d args", fname, argc));
        return false;
    }
    const char *repeat_type = (variadic && plen > 0) ? params[plen - 1] : "";
    for (int i = 0; i < argc; i++) {
        const char *want = (i < plen) ? params[i] : (variadic ? repeat_type : "");
        size_t wl = strlen(want);
        char wbuf[64];
        if (wl > 0 && want[wl - 1] == '?') {
            if (wl >= sizeof(wbuf)) wl = sizeof(wbuf) - 1;
            memcpy(wbuf, want, wl - 1);
            wbuf[wl - 1] = '\0';
            want = wbuf;
        }
        if (want[0] == '\0' || strcmp(want, "any") == 0) continue;
        const char *got = xsh_typeof_cstr(argv[i]);
        if (!xsh_matches_expected_type(want, got)) {
            *out_err = xsh_set_pending_err(ctx, xval_error(ctx, loc, "Type mismatch calling %s: argument %d expected %s, received %s", fname, i + 1, want, got));
            return false;
        }
    }
    return true;
}

static inline bool xsh_check_recorded_type(XCtx *ctx, const char *fname, int argc, const XVal *argv, XLoc loc, XVal *out_err) {
    pthread_mutex_lock(&g_env_mu);
    for (size_t i = 0; i < g_type_sigs_len; i++) {
        if (strcmp(g_type_sigs[i].name, fname) == 0) {
            int n = g_type_sigs[i].n_sig;
            const char **s = g_type_sigs[i].sig;
            pthread_mutex_unlock(&g_env_mu);
            return xsh_check_type_sig(ctx, fname, n, s, argc, argv, loc, out_err);
        }
    }
    pthread_mutex_unlock(&g_env_mu);
    return true;
}

static inline XVal xsh_call_closure(XCtx *ctx, XClosure *cl, int argc, const XVal *argv, uint8_t mode, XLoc loc) {
    if (!cl) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "null closure"));
    if (cl->bare_ellipsis) {
        xsh_raise(ctx, loc, "varargs '...' needs a preceding parameter name to collect into, e.g. {first rest ...}");
    }
    if (cl->variadic) {
        int fixed = cl->arity - 1;
        if (argc < fixed) {
            return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args: expected at least %d, received %d", fixed, argc));
        }
        XVal *pargs = (XVal *)xarena_alloc(&ctx->arena, (size_t)cl->arity * sizeof(XVal));
        for (int i = 0; i < fixed; i++) pargs[i] = argv[i];
        int tail_n = argc - fixed;
        XVal *titems = (XVal *)xarena_alloc(&ctx->arena, (size_t)(tail_n > 0 ? tail_n : 1) * sizeof(XVal));
        for (int i = 0; i < tail_n; i++) titems[i] = argv[fixed + i];
        pargs[fixed] = xval_from_xlist((XList){titems, (uint32_t)tail_n});
        return cl->fn(ctx, cl, mode, cl->arity, pargs);
    }
    if (argc != cl->arity) {
        return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched lambda args: expected %d, received %d", cl->arity, argc));
    }
    return cl->fn(ctx, cl, mode, argc, argv);
}

static inline XVal xsh_eval_tree(XCtx *ctx, XVal tree, uint8_t mode, XLoc loc);

static inline XVal xsh_pipe_exec_list(XCtx *ctx, XList stages, bool capture, XLoc loc) {
    uint32_t n = stages.len;
    if (n == 0) return xval_void();
    if (n == 1) {
        XList cmd = xsh_val_to_xlist(ctx, stages.items[0], loc, "pipe");
        if (cmd.len == 0) return xval_void();
        return xsh_exec_external(ctx, cmd.items[0], (int)cmd.len - 1, cmd.items + 1, capture ? XSH_MODE_CAPTURE : XSH_MODE_SCRIPT, loc);
    }
    int (*pipes)[2] = (int (*)[2])malloc((size_t)(n - 1) * sizeof(int[2]));
    for (uint32_t i = 0; i < n - 1; i++) {
        if (xsh_pipe_cloexec(pipes[i]) != 0) {
            for (uint32_t j = 0; j < i; j++) { close(pipes[j][0]); close(pipes[j][1]); }
            free(pipes);
            xsh_raise(ctx, loc, "pipe: failed to create pipe");
        }
    }
    int cap_pipe[2] = {-1, -1};
    if (capture && xsh_pipe_cloexec(cap_pipe) != 0) {
        for (uint32_t j = 0; j < n - 1; j++) { close(pipes[j][0]); close(pipes[j][1]); }
        free(pipes);
        xsh_raise(ctx, loc, "pipe: failed to create capture pipe");
    }
    pid_t *pids = (pid_t *)calloc(n, sizeof(pid_t));
    fflush(stdout);
    fflush(stderr);
    for (uint32_t i = 0; i < n; i++) {
        XList cmd = xsh_val_to_xlist(ctx, stages.items[i], loc, "pipe");
        if (cmd.len == 0) continue;
        XStr hs = xsh_val_to_xstr(ctx, cmd.items[0]);
        char *hc = (char *)malloc(hs.len + 1);
        memcpy(hc, hs.ptr, hs.len);
        hc[hs.len] = '\0';
        char *full = xsh_search_path(hc);
        if (!full) {
            for (uint32_t j = 0; j < n - 1; j++) { close(pipes[j][0]); close(pipes[j][1]); }
            if (capture) { close(cap_pipe[0]); close(cap_pipe[1]); }
            free(pipes); free(pids);
            XVal err = xval_error(ctx, loc, "pipe: could not find %s in PATH", hc);
            free(hc);
            return xsh_set_pending_err(ctx, err);
        }
        int vcap = 16 + (int)cmd.len, vlen = 0;
        char **vec = (char **)malloc((size_t)vcap * sizeof(char *));
        vec[vlen++] = full;
        xsh_flatten_cmd_words(ctx, (int)cmd.len - 1, cmd.items + 1, &vec, &vlen, &vcap);
        vec[vlen] = NULL;
        free(hc);
        pid_t pid = fork();
        if (pid == 0) {
            signal(SIGPIPE, SIG_DFL);
            if (i > 0) dup2(pipes[i - 1][0], STDIN_FILENO);
            if (i < n - 1) dup2(pipes[i][1], STDOUT_FILENO);
            else if (capture) dup2(cap_pipe[1], STDOUT_FILENO);
            for (uint32_t j = 0; j < n - 1; j++) { close(pipes[j][0]); close(pipes[j][1]); }
            if (capture) { close(cap_pipe[0]); close(cap_pipe[1]); }
            execv(full, vec);
            _exit(127);
        }
        pids[i] = pid;
        for (int k = 0; k < vlen; k++) free(vec[k]);
        free(vec);
    }
    for (uint32_t j = 0; j < n - 1; j++) { close(pipes[j][0]); close(pipes[j][1]); }
    free(pipes);
    char *outbuf = NULL;
    size_t outlen = 0, outcap = 0;
    if (capture) {
        close(cap_pipe[1]);
        outcap = 4096;
        outbuf = (char *)malloc(outcap);
        char chunk[4096];
        ssize_t r;
        while ((r = read(cap_pipe[0], chunk, sizeof(chunk))) > 0) {
            if (outlen + (size_t)r + 1 > outcap) {
                outcap = (outlen + (size_t)r + 1) * 2;
                outbuf = (char *)realloc(outbuf, outcap);
            }
            memcpy(outbuf + outlen, chunk, (size_t)r);
            outlen += (size_t)r;
        }
        close(cap_pipe[0]);
        outbuf[outlen] = '\0';
    }
    int last_rc = 0;
    for (uint32_t i = 0; i < n; i++) {
        if (pids[i] > 0) {
            int status = 0;
            waitpid(pids[i], &status, 0);
            if (i == n - 1) last_rc = xsh_wait_exit_code(status);
        }
    }
    free(pids);
    xsh_set_last_exit_code(last_rc);
    if (capture) {
        XVal * restrict res = (XVal *)xarena_alloc(&ctx->arena, 3 * sizeof(XVal));
        res[0] = xval_int(last_rc);
        res[1] = xval_str_arena(ctx, outbuf ? outbuf : "", outlen);
        res[2] = xval_str_static("", 0);
        free(outbuf);
        return xval_from_xlist((XList){res, 3});
    }
    return xval_void();
}

static inline XVal xsh_call_named_builtin(XCtx *ctx, const char *name, int argc, const XVal *argv, uint8_t mode, XLoc loc) {
    if (strcmp(name, "+") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to +"));
        return xval_int(xsh_val_to_int64(ctx, argv[0], loc, "+") + xsh_val_to_int64(ctx, argv[1], loc, "+"));
    }
    if (strcmp(name, "-") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to -"));
        return xval_int(xsh_val_to_int64(ctx, argv[0], loc, "-") - xsh_val_to_int64(ctx, argv[1], loc, "-"));
    }
    if (strcmp(name, "*") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to *"));
        return xval_int(xsh_val_to_int64(ctx, argv[0], loc, "*") * xsh_val_to_int64(ctx, argv[1], loc, "*"));
    }
    if (strcmp(name, "/") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to /"));
        int64_t b = xsh_val_to_int64(ctx, argv[1], loc, "/");
        if (b == 0) xsh_raise(ctx, loc, "division by zero");
        return xval_int(xsh_val_to_int64(ctx, argv[0], loc, "/") / b);
    }
    if (strcmp(name, "+.") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to +."));
        return xval_float(xsh_val_to_double(ctx, argv[0], loc, "+.") + xsh_val_to_double(ctx, argv[1], loc, "+."));
    }
    if (strcmp(name, "-.") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to -."));
        return xval_float(xsh_val_to_double(ctx, argv[0], loc, "-.") - xsh_val_to_double(ctx, argv[1], loc, "-."));
    }
    if (strcmp(name, "*.") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to *."));
        return xval_float(xsh_val_to_double(ctx, argv[0], loc, "*.") * xsh_val_to_double(ctx, argv[1], loc, "*."));
    }
    if (strcmp(name, "/.") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to /."));
        return xval_float(xsh_val_to_double(ctx, argv[0], loc, "/.") / xsh_val_to_double(ctx, argv[1], loc, "/."));
    }
    if (strcmp(name, "gt") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to gt"));
        return xval_int(xsh_val_to_int64(ctx, argv[0], loc, "gt") > xsh_val_to_int64(ctx, argv[1], loc, "gt") ? 1 : 0);
    }
    if (strcmp(name, "lt") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to lt"));
        return xval_int(xsh_val_to_int64(ctx, argv[0], loc, "lt") < xsh_val_to_int64(ctx, argv[1], loc, "lt") ? 1 : 0);
    }
    if (strcmp(name, "gt.") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to gt."));
        return xval_intstr_arena(ctx, xsh_val_to_double(ctx, argv[0], loc, "gt.") > xsh_val_to_double(ctx, argv[1], loc, "gt.") ? 1 : 0);
    }
    if (strcmp(name, "lt.") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to lt."));
        return xval_intstr_arena(ctx, xsh_val_to_double(ctx, argv[0], loc, "lt.") < xsh_val_to_double(ctx, argv[1], loc, "lt.") ? 1 : 0);
    }
    if (strcmp(name, "eq") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to eq"));
        return xval_intstr_arena(ctx, xsh_vals_equal(ctx, argv[0], argv[1]) ? 1 : 0);
    }
    if (strcmp(name, "nand") == 0) {
        if (argc != 2) xsh_raise(ctx, loc, "nand expects at least 2 argument(s), got %d", argc);
        XStr s0 = xsh_val_to_xstr(ctx, argv[0]);
        XStr s1 = xsh_val_to_xstr(ctx, argv[1]);
        bool both1 = (s0.len == 1 && s0.ptr[0] == '1' && s1.len == 1 && s1.ptr[0] == '1');
        return xval_intstr_arena(ctx, both1 ? 0 : 1);
    }
    if (strcmp(name, "puts") == 0) {
        return xval_from_xstr(xsh_puts_vals(ctx, argc, argv, true));
    }
    if (strcmp(name, "put") == 0) {
        return xval_from_xstr(xsh_puts_vals(ctx, argc, argv, false));
    }
    if (strcmp(name, "format") == 0) {
        return xval_from_xstr(xsh_format_vals(ctx, argc, argv));
    }
    if (strcmp(name, "dump") == 0) {
        if (argc < 1) xsh_raise(ctx, loc, "dump expects at least 1 argument(s), got 0");
        XStr s = xsh_val_to_xstr(ctx, argv[0]);
        return xval_from_xstr(s);
    }
    if (strcmp(name, "set") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to set"));
        XStr k = xsh_val_to_xstr(ctx, argv[0]);
        char *kc = xarena_strdup(&ctx->arena, k.ptr, k.len);
        xsh_setenv_val(ctx, kc, argv[1], loc);
        return xval_void();
    }
    if (strcmp(name, "list") == 0) {
        XVal *items = (XVal *)xarena_alloc(&ctx->arena, (size_t)(argc > 0 ? argc : 1) * sizeof(XVal));
        if (argc > 0) memcpy(items, argv, (size_t)argc * sizeof(XVal));
        return xval_from_xlist((XList){items, (uint32_t)argc});
    }
    if (strcmp(name, "cons") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to cons"));
        return xsh_cons(ctx, argv[0], argv[1], loc);
    }
    if (strcmp(name, "empty?") == 0) {
        if (argc != 1) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to empty?"));
        return xval_intstr_arena(ctx, xsh_empty(ctx, argv[0], loc));
    }
    if (strcmp(name, "length") == 0) {
        if (argc != 1) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to length"));
        return xval_intstr_arena(ctx, xsh_length(ctx, argv[0], loc));
    }
    if (strcmp(name, "lindex") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to lindex"));
        return xsh_lindex(ctx, argv[0], argv[1], loc);
    }
    if (strcmp(name, "lset") == 0) {
        if (argc != 3) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to lset"));
        return xsh_lset(ctx, argv[0], argv[1], argv[2], loc);
    }
    if (strcmp(name, "lrange") == 0) {
        if (argc != 3) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to lrange"));
        return xsh_lrange(ctx, argv[0], argv[1], argv[2], loc);
    }
    if (strcmp(name, "dict") == 0) {
        return xsh_dict_new(ctx, argc, argv, loc);
    }
    if (strcmp(name, "dict-get") == 0) {
        if (argc != 2 && argc != 3) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to dict-get"));
        return xsh_dict_get(ctx, argc, argv, loc);
    }
    if (strcmp(name, "dict-set") == 0) {
        if (argc != 3) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to dict-set"));
        return xsh_dict_set(ctx, argv[0], argv[1], argv[2], loc);
    }
    if (strcmp(name, "dict-has?") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to dict-has?"));
        xsh_require_dict(ctx, argv[0], loc, "dict-has?");
        bool found = false;
        xsh_dict_find(ctx, argv[0], xsh_dict_key(ctx, argv[1], loc, "dict-has?"), &found);
        return xval_intstr_arena(ctx, found ? 1 : 0);
    }
    if (strcmp(name, "dict-del") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to dict-del"));
        return xsh_dict_del(ctx, argv[0], argv[1], loc);
    }
    if (strcmp(name, "dict-keys") == 0) {
        if (argc != 1) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to dict-keys"));
        return xsh_dict_items(ctx, argv[0], 0, loc, "dict-keys");
    }
    if (strcmp(name, "dict-values") == 0) {
        if (argc != 1) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to dict-values"));
        return xsh_dict_items(ctx, argv[0], 1, loc, "dict-values");
    }
    if (strcmp(name, "dict-pairs") == 0) {
        if (argc != 1) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to dict-pairs"));
        return xsh_dict_items(ctx, argv[0], 2, loc, "dict-pairs");
    }
    if (strcmp(name, "split") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to split"));
        return xval_from_xlist(xsh_split(ctx, xsh_val_to_xstr(ctx, argv[0]), xsh_val_to_xstr(ctx, argv[1])));
    }
    if (strcmp(name, "join") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to join"));
        return xval_from_xstr(xsh_join(ctx, argv[0], xsh_val_to_xstr(ctx, argv[1]), loc));
    }
    if (strcmp(name, "chr") == 0) {
        if (argc != 1) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to chr"));
        return xval_from_xstr(xsh_chr(ctx, xsh_val_to_int64(ctx, argv[0], loc, "chr"), loc));
    }
    if (strcmp(name, "ord") == 0) {
        if (argc != 1) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to ord"));
        return xval_int(xsh_ord(xsh_val_to_xstr(ctx, argv[0])));
    }
    if (strcmp(name, "substr") == 0) {
        if (argc != 3) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to substr"));
        XStr s = xsh_val_to_xstr(ctx, argv[0]);
        int64_t st = xsh_val_to_int64(ctx, argv[1], loc, "substr start");
        int64_t ln = xsh_val_to_int64(ctx, argv[2], loc, "substr len");
        return xval_from_xstr(xsh_substr(ctx, s, st, ln));
    }
    if (strcmp(name, "string-find") == 0) {
        if (argc != 2 && argc != 3) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to string-find"));
        int64_t st = argc == 3 ? xsh_val_to_int64(ctx, argv[2], loc, "string-find start") : 0;
        return xval_int(xsh_string_find(xsh_val_to_xstr(ctx, argv[0]), xsh_val_to_xstr(ctx, argv[1]), st));
    }
    if (strcmp(name, "string-replace") == 0) {
        if (argc != 3) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to string-replace"));
        XStr r = xsh_string_replace(ctx, xsh_val_to_xstr(ctx, argv[0]), xsh_val_to_xstr(ctx, argv[1]), xsh_val_to_xstr(ctx, argv[2]), loc);
        return xval_from_xstr(r);
    }
    if (strcmp(name, "argv") == 0) {
        return xval_from_xlist(xsh_argv_list(ctx));
    }
    if (strcmp(name, "writefile") == 0) {
        if (argc != 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to writefile"));
        XStr p = xsh_val_to_xstr(ctx, argv[0]);
        XStr d = xsh_val_to_xstr(ctx, argv[1]);
        xsh_writefile(ctx, xarena_strdup(&ctx->arena, p.ptr, p.len), d, loc);
        return xval_void();
    }
    if (strcmp(name, "readline") == 0) {
        return xval_from_xlist(xsh_readline(ctx));
    }
    if (strcmp(name, "getenv") == 0) {
        if (argc != 1) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to getenv"));
        XStr k = xsh_val_to_xstr(ctx, argv[0]);
        const char *val = getenv(xarena_strdup(&ctx->arena, k.ptr, k.len));
        if (!val) return xval_str_static("", 0);
        return xval_str_arena(ctx, val, strlen(val));
    }
    if (strcmp(name, "exec-cmd") == 0) {
        if (argc < 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to exec-cmd"));
        XList al = xsh_val_to_xlist(ctx, argv[1], loc, "exec-cmd");
        uint8_t cmode = XSH_MODE_SCRIPT;
        if (argc >= 3 && xsh_val_to_int64(ctx, argv[2], loc, "exec-cmd") != 0) cmode = XSH_MODE_CAPTURE;
        return xsh_exec_external(ctx, argv[0], (int)al.len, al.items, cmode, loc);
    }
    if (strcmp(name, "try-exec-cmd") == 0) {
        if (argc < 2) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to try-exec-cmd"));
        XList al = xsh_val_to_xlist(ctx, argv[1], loc, "try-exec-cmd");
        uint8_t cmode = XSH_MODE_SCRIPT;
        if (argc >= 3 && xsh_val_to_int64(ctx, argv[2], loc, "try-exec-cmd") != 0) cmode = XSH_MODE_CAPTURE;
        XVal res = xsh_exec_external(ctx, argv[0], (int)al.len, al.items, cmode, loc);
        XVal * restrict pair = (XVal *)xarena_alloc(&ctx->arena, 2 * sizeof(XVal));
        if (ctx->pending_err) {
            const char *msg = ctx->pending_err->msg ? ctx->pending_err->msg : "error";
            pair[0] = xval_int(0);
            pair[1] = xval_str_arena(ctx, msg, strlen(msg));
            ctx->pending_err = NULL;
            xsh_set_last_exit_code(127);
        } else {
            pair[0] = xval_int(1);
            pair[1] = res;
        }
        return xval_from_xlist((XList){pair, 2});
    }
    if (strcmp(name, "realpath") == 0) {
        if (argc != 1) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to realpath"));
        XStr p = xsh_val_to_xstr(ctx, argv[0]);
        return xval_from_xlist(xsh_realpath_info(ctx, xarena_strdup(&ctx->arena, p.ptr, p.len)));
    }
    if (strcmp(name, "file-exists?") == 0) {
        if (argc != 1) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to file-exists?"));
        XStr p = xsh_val_to_xstr(ctx, argv[0]);
        return xval_int(xsh_file_exists(xarena_strdup(&ctx->arena, p.ptr, p.len)));
    }
    if (strcmp(name, "isatty?") == 0) {
        return xval_int(isatty(STDIN_FILENO) ? 1 : 0);
    }
    if (strcmp(name, "tty-raw-enter") == 0) {
        return xval_int(xsh_tty_raw_enter());
    }
    if (strcmp(name, "tty-raw-exit") == 0) {
        xsh_tty_raw_exit();
        return xval_void();
    }
    if (strcmp(name, "tty-size") == 0) {
        return xval_from_xlist(xsh_tty_size(ctx));
    }
    if (strcmp(name, "tty-read-key") == 0) {
        return xval_from_xlist(xsh_tty_read_key(ctx));
    }
    if (strcmp(name, "tty-write") == 0) {
        if (argc >= 1) {
            XStr s = xsh_val_to_xstr(ctx, argv[0]);
            if (s.len > 0 && s.ptr) fwrite(s.ptr, 1, s.len, stdout);
            fflush(stdout);
        }
        return xval_void();
    }
    if (strcmp(name, "path-execs") == 0) {
        return xval_from_xlist(xsh_path_execs(ctx));
    }
    if (strcmp(name, "list-dirs") == 0) {
        const char *d = ".";
        if (argc >= 1) {
            XStr ds = xsh_val_to_xstr(ctx, argv[0]);
            d = xarena_strdup(&ctx->arena, ds.ptr, ds.len);
        }
        return xval_from_xlist(xsh_list_dirs(ctx, d));
    }
    if (strcmp(name, "mkdir-p") == 0) {
        if (argc >= 1) {
            XStr ds = xsh_val_to_xstr(ctx, argv[0]);
            mkdir(xarena_strdup(&ctx->arena, ds.ptr, ds.len), 0755);
        }
        return xval_void();
    }
    if (strcmp(name, "pipe-exec") == 0) {
        if (argc < 1) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to pipe-exec"));
        XList stgs = xsh_val_to_xlist(ctx, argv[0], loc, "pipe-exec");
        bool cap = argc >= 2 && xsh_val_to_int64(ctx, argv[1], loc, "pipe-exec") != 0;
        return xsh_pipe_exec_list(ctx, stgs, cap, loc);
    }
    if (strcmp(name, "trimRight") == 0) {
        if (argc < 1) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "trimRight requires a string"));
        return xval_from_xstr(xsh_trim_right(ctx, xsh_val_to_xstr(ctx, argv[0])));
    }
    if (strcmp(name, "glob") == 0) {
        if (argc != 1) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to glob"));
        XStr p = xsh_val_to_xstr(ctx, argv[0]);
        char *pc = xarena_strdup(&ctx->arena, p.ptr, p.len);
        return xval_from_xlist(xsh_glob(ctx, pc, loc));
    }
    if (strcmp(name, "files") == 0) {
        const char *d = ".";
        if (argc >= 1) {
            XStr ds = xsh_val_to_xstr(ctx, argv[0]);
            d = xarena_strdup(&ctx->arena, ds.ptr, ds.len);
        }
        return xval_from_xlist(xsh_files(ctx, d, loc));
    }
    if (strcmp(name, "loadfile") == 0) {
        if (argc != 1) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to loadfile"));
        XStr p = xsh_val_to_xstr(ctx, argv[0]);
        return xval_from_xstr(xsh_loadfile(ctx, xarena_strdup(&ctx->arena, p.ptr, p.len), loc));
    }
    if (strcmp(name, "cd") == 0) {
        if (argc > 1) return xsh_set_pending_err(ctx, xval_error(ctx, loc, "Mismatched args to cd"));
        if (argc == 0) {
            const char *h = getenv("HOME");
            xsh_change_dir(ctx, h ? h : "/", loc);
        } else {
            XStr ts = xsh_val_to_xstr(ctx, argv[0]);
            if (ts.len == 1 && ts.ptr[0] == '-') {
                const char *old = getenv("OLDPWD");
                if (!old || !old[0]) xsh_raise(ctx, loc, "cd: OLDPWD not set (no previous directory yet)");
                xsh_change_dir(ctx, old, loc);
            } else {
                xsh_change_dir(ctx, xarena_strdup(&ctx->arena, ts.ptr, ts.len), loc);
            }
        }
        return xval_void();
    }
    if (strcmp(name, "..") == 0) {
        xsh_change_dir(ctx, "..", loc);
        return xval_void();
    }
    if (strcmp(name, "cwd") == 0 || strcmp(name, "pwd") == 0) {
        return xval_from_xstr(xsh_cwd(ctx));
    }
    if (strcmp(name, "dirs") == 0) {
        return xval_from_xlist(xsh_dirs(ctx));
    }
    if (strcmp(name, "clear") == 0) {
        printf("\033[H\033[2J");
        fflush(stdout);
        return xval_void();
    }
    if (strcmp(name, "now") == 0) {
        const char *lay = NULL;
        if (argc >= 1) {
            XStr ls = xsh_val_to_xstr(ctx, argv[0]);
            lay = xarena_strdup(&ctx->arena, ls.ptr, ls.len);
        }
        return xval_from_xstr(xsh_now(ctx, lay));
    }
    if (strcmp(name, "hostname") == 0) return xval_from_xstr(xsh_hostname(ctx));
    if (strcmp(name, "user") == 0) return xval_from_xstr(xsh_username(ctx));
    if (strcmp(name, "last-exit-code") == 0) return xval_intstr_arena(ctx, xsh_get_last_exit_code());
    if (strcmp(name, "prompt") == 0) {
        if (argc != 1) xsh_raise(ctx, loc, "prompt requires 1 argument");
        if (argv[0].tag != XTAG_CLOSURE) xsh_raise(ctx, loc, "prompt argument must be a lambda");
        return xval_void();
    }
    if (strcmp(name, "sleep") == 0) {
        if (argc == 1) {
            int64_t ms = xsh_val_to_int64(ctx, argv[0], loc, "sleep");
            if (ms > 0) {
                struct timespec ts;
                ts.tv_sec = ms / 1000;
                ts.tv_nsec = (ms % 1000) * 1000000L;
                nanosleep(&ts, NULL);
            }
        }
        return xval_void();
    }
    if (strcmp(name, "exit") == 0) {
        if (argc == 0) exit(0);
        exit((int)xsh_val_to_int64(ctx, argv[0], loc, "exit"));
    }
    if (strcmp(name, "return") == 0 || strcmp(name, "id") == 0) {
        if (argc < 1) xsh_raise(ctx, loc, "%s expects at least 1 argument(s)", name);
        return argv[0];
    }
    if (strcmp(name, "seq") == 0) {
        if (argc == 0) return xval_void();
        return argv[argc - 1];
    }
    if (strcmp(name, "typeof") == 0) {
        if (argc < 1) xsh_raise(ctx, loc, "Missing arg");
        const char *ts = xsh_typeof_cstr(argv[0]);
        return xval_str_static(ts, (uint32_t)strlen(ts));
    }
    if (strcmp(name, "run") == 0) return xsh_run_builtin(ctx, argc, argv, loc);
    if (strcmp(name, "background") == 0) return xsh_background_builtin(ctx, argc, argv, loc);
    if (strcmp(name, "jobs") == 0) return xval_from_xlist(xsh_jobs_builtin(ctx));
    if (strcmp(name, "wait") == 0) {
        if (argc < 1) xsh_raise(ctx, loc, "wait expects at least 1 argument(s)");
        return xval_from_xlist(xsh_wait_builtin(ctx, argv[0], loc));
    }
    if (strcmp(name, "follow") == 0) {
        if (argc < 1) xsh_raise(ctx, loc, "follow expects at least 1 argument(s)");
        xsh_follow_builtin(ctx, argv[0], loc);
        return xval_void();
    }
    if (strcmp(name, "kill") == 0 || strcmp(name, "stop") == 0 || strcmp(name, "cont") == 0 || strcmp(name, "bg") == 0) {
        if (argc < 1) xsh_raise(ctx, loc, "%s expects at least 1 argument(s)", name);
        xsh_signal_job(ctx, argv[0], name, loc);
        return xval_void();
    }
    if (strcmp(name, "fg") == 0) {
        if (argc < 1) xsh_raise(ctx, loc, "fg expects at least 1 argument(s)");
        xsh_signal_job(ctx, argv[0], "fg", loc);
        xsh_follow_builtin(ctx, argv[0], loc);
        return xval_void();
    }
    if (strcmp(name, "tron") == 0) { g_want_trace = 1; return xval_str_static("Trace on", 8); }
    if (strcmp(name, "troff") == 0) { g_want_trace = 0; return xval_str_static("Trace off", 9); }
    if (strcmp(name, "dron") == 0) { g_want_debug = 1; return xval_str_static("Debug on", 8); }
    if (strcmp(name, "droff") == 0) { g_want_debug = 0; return xval_str_static("Debug off", 9); }
    if (strcmp(name, "eval") == 0) {
        if (argc < 1) xsh_raise(ctx, loc, "eval expects at least 1 argument(s), got 0");
        return xsh_eval_tree(ctx, argv[0], mode, loc);
    }

    /* Fall through to external command */
    return xsh_exec_external(ctx, xval_sym_static(name, (uint32_t)strlen(name)), argc, argv, mode, loc);
}

static inline XVal xsh_call_dynamic(XCtx *ctx, XVal callee, int argc, const XVal *argv, uint8_t mode, XLoc loc) {
    if (callee.tag == XTAG_CLOSURE) {
        return xsh_call_closure(ctx, callee.as.clos, argc, argv, mode, loc);
    }
    if (callee.tag == XTAG_LIST || callee.tag == XTAG_INTLIST) {
        XVal *items = (XVal *)xarena_alloc(&ctx->arena, (size_t)(argc + 1) * sizeof(XVal));
        items[0] = callee;
        if (argc > 0) memcpy(items + 1, argv, (size_t)argc * sizeof(XVal));
        return xval_from_xlist((XList){items, (uint32_t)(argc + 1)});
    }
    XStr ns = xsh_val_to_xstr(ctx, callee);
    char *name = xarena_strdup(&ctx->arena, ns.ptr, ns.len);
    if (name[0] == '\0') return xval_void();

    XVal err_v;
    if (!xsh_check_recorded_type(ctx, name, argc, argv, loc, &err_v)) {
        return err_v;
    }

    XDynFuncEntry df;
    if (xsh_lookup_dyn_func(name, &df)) {
        XClosure cl;
        memset(&cl, 0, sizeof(cl));
        cl.fn = df.fn;
        cl.arity = df.arity;
        cl.variadic = df.variadic;
        cl.bare_ellipsis = df.bare_ellipsis;
        cl.param_desc = df.param_desc;
        return xsh_call_closure(ctx, &cl, argc, argv, mode, loc);
    }
    if (callee.tag == XTAG_STR && callee.flags == 0) {
        /* Quoted string heads still match builtins if named, else return literal data */
        if (strcmp(name, "+") == 0 || strcmp(name, "-") == 0 || strcmp(name, "*") == 0 || strcmp(name, "/") == 0 ||
            strcmp(name, "puts") == 0 || strcmp(name, "put") == 0 || strcmp(name, "id") == 0 || strcmp(name, "return") == 0) {
            return xsh_call_named_builtin(ctx, name, argc, argv, mode, loc);
        }
        return callee;
    }
    return xsh_call_named_builtin(ctx, name, argc, argv, mode, loc);
}

/* =========================================================================
 * Runtime Tree Evaluator & Mini Parser (Compiled only when XSH_HAS_EVAL)
 * ========================================================================= */

#if XSH_HAS_EVAL

static inline XVal xsh_eval_node(XCtx *ctx, XVal node, uint8_t mode, XLoc loc, bool is_top_stmt);

static inline XVal xsh_eval_list_call(XCtx *ctx, XList xl, uint8_t mode, XLoc loc) {
    if (xl.len == 0) return xval_void();

    /* First reduce each item (resolving $ENV and sub-calls) */
    XVal *red = (XVal *)xarena_alloc(&ctx->arena, (size_t)xl.len * sizeof(XVal));
    for (uint32_t i = 0; i < xl.len; i++) {
        XVal it = xl.items[i];
        if (it.flags & XVAL_FLAG_BARRIER) {
            red[i] = it;
            continue;
        }
        if (it.tag == XTAG_LIST && it.len > 0 && it.pad == 1 /* subcall '[' */) {
            red[i] = xsh_eval_node(ctx, it, XSH_MODE_CAPTURE, loc, false);
            if (ctx->pending_err || red[i].tag == XTAG_ERROR) return red[i];
        } else if (it.tag == XTAG_SYM && it.len > 0 && it.as.str[0] == '$') {
            if (it.len == 1) xsh_raise(ctx, loc, "$ found without variable name.");
            char *vn = xarena_strdup(&ctx->arena, it.as.str + 1, it.len - 1);
            red[i] = xval_from_xstr(xsh_getenv_req(ctx, vn, loc));
        } else {
            red[i] = it;
        }
    }

    XVal head = red[0];
    int argc = (int)xl.len - 1;
    const XVal *argv = red + 1;

    if (head.tag == XTAG_SYM && head.len == 3 && memcmp(head.as.str, "seq", 3) == 0) {
        if (argc == 0) return xval_void();
        return argv[argc - 1];
    }
    if (head.tag == XTAG_SYM && head.len == 2 && memcmp(head.as.str, "if", 2) == 0) {
        if (argc != 4) xsh_raise(ctx, loc, "if requires both branches");
        XStr es = xsh_val_to_xstr(ctx, argv[2]);
        if (es.len != 4 || memcmp(es.ptr, "else", 4) != 0) xsh_raise(ctx, loc, "if requires else");
        int64_t cond = xsh_val_to_int64(ctx, argv[0], loc, "if condition");
        return xsh_eval_tree(ctx, cond != 0 ? argv[1] : argv[3], mode, loc);
    }
    return xsh_call_dynamic(ctx, head, argc, argv, mode, loc);
}

static inline XVal xsh_eval_node(XCtx *ctx, XVal node, uint8_t mode, XLoc loc, bool is_top_stmt) {
    if (node.tag != XTAG_LIST && node.tag != XTAG_INTLIST) return node;
    XList xl = xsh_val_to_xlist(ctx, node, loc, "eval");
    if (xl.len == 0) return xval_void();
    /* If any element is a statement sublist (pad == 2 from newline), execute sequentially */
    if (is_top_stmt && xl.items[0].tag == XTAG_LIST && xl.items[0].pad == 2) {
        XVal res = xval_void();
        for (uint32_t i = 0; i < xl.len; i++) {
            res = xsh_eval_list_call(ctx, xsh_val_to_xlist(ctx, xl.items[i], loc, "eval"), mode, loc);
            if (ctx->pending_err || res.tag == XTAG_ERROR) return res;
        }
        return res;
    }
    return xsh_eval_list_call(ctx, xl, mode, loc);
}

static inline XVal xsh_eval_tree(XCtx *ctx, XVal tree, uint8_t mode, XLoc loc) {
    tree.flags &= (uint8_t)~XVAL_FLAG_BARRIER;
    return xsh_eval_node(ctx, tree, mode, loc, true);
}

/* Mini parser for HTTP /eval server */
static inline XVal xsh_mini_parse_list(XCtx *ctx, const char **p, char close_ch, bool split_lines) {
    size_t scap = 8, slen = 0;
    XVal *stmts = (XVal *)malloc(scap * sizeof(XVal));
    size_t wcap = 8, wlen = 0;
    XVal *words = (XVal *)malloc(wcap * sizeof(XVal));

    const char *s = *p;
    while (*s) {
        char c = *s;
        if (close_ch && c == close_ch) { s++; break; }
        if (c == '\n') {
            s++;
            if (split_lines && wlen > 0) {
                XVal *wi = (XVal *)xarena_alloc(&ctx->arena, wlen * sizeof(XVal));
                memcpy(wi, words, wlen * sizeof(XVal));
                XVal st = xval_from_xlist((XList){wi, (uint32_t)wlen});
                st.pad = 2;
                if (slen == scap) { scap *= 2; stmts = (XVal *)realloc(stmts, scap * sizeof(XVal)); }
                stmts[slen++] = st;
                wlen = 0;
            }
            continue;
        }
        if (c == ' ' || c == '\t' || c == '\r') { s++; continue; }
        if (c == '#') { while (*s && *s != '\n') s++; continue; }
        XVal item = xval_void();
        if (c == '"') {
            s++;
            size_t bcap = 32, blen = 0;
            char *buf = (char *)malloc(bcap);
            while (*s && *s != '"') {
                if (*s == '\\' && s[1]) s++;
                if (blen + 2 > bcap) { bcap *= 2; buf = (char *)realloc(buf, bcap); }
                buf[blen++] = *s++;
            }
            if (*s == '"') s++;
            item = xval_str_arena(ctx, buf, blen);
            free(buf);
        } else if (c == '[') {
            s++;
            item = xsh_mini_parse_list(ctx, &s, ']', false);
            item.pad = 1;
        } else if (c == '{') {
            s++;
            item = xsh_mini_parse_list(ctx, &s, '}', false);
            item.pad = 0;
        } else {
            const char *st = s;
            while (*s && *s != ' ' && *s != '\t' && *s != '\r' && *s != '\n' &&
                   *s != '[' && *s != ']' && *s != '{' && *s != '}' && *s != '"' && *s != '#') {
                s++;
            }
            item = xval_sym_arena(ctx, st, (size_t)(s - st));
        }
        if (wlen == wcap) { wcap *= 2; words = (XVal *)realloc(words, wcap * sizeof(XVal)); }
        words[wlen++] = item;
    }
    *p = s;
    if (split_lines && slen > 0) {
        if (wlen > 0) {
            XVal *wi = (XVal *)xarena_alloc(&ctx->arena, wlen * sizeof(XVal));
            memcpy(wi, words, wlen * sizeof(XVal));
            XVal st = xval_from_xlist((XList){wi, (uint32_t)wlen});
            st.pad = 2;
            if (slen == scap) { scap *= 2; stmts = (XVal *)realloc(stmts, scap * sizeof(XVal)); }
            stmts[slen++] = st;
        }
        free(words);
        XVal *si = (XVal *)xarena_alloc(&ctx->arena, slen * sizeof(XVal));
        memcpy(si, stmts, slen * sizeof(XVal));
        free(stmts);
        return xval_from_xlist((XList){si, (uint32_t)slen});
    }
    free(stmts);
    XVal *wi = (XVal *)xarena_alloc(&ctx->arena, (wlen ? wlen : 1) * sizeof(XVal));
    if (wlen > 0) memcpy(wi, words, wlen * sizeof(XVal));
    free(words);
    return xval_from_xlist((XList){wi, (uint32_t)wlen});
}

#else
static inline XVal xsh_eval_tree(XCtx *ctx, XVal tree, uint8_t mode, XLoc loc) {
    (void)ctx; (void)tree; (void)mode; (void)loc;
    return xval_void();
}
#endif /* XSH_HAS_EVAL */

#if XSH_HAS_EVAL_SERVER
static inline int xsh_hex_val(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static inline char *xsh_url_decode(const char *s, size_t len) {
    char *out = (char *)malloc(len + 1);
    size_t pos = 0;
    for (size_t i = 0; i < len; i++) {
        if (s[i] == '+') {
            out[pos++] = ' ';
        } else if (s[i] == '%' && i + 2 < len) {
            int h1 = xsh_hex_val(s[i + 1]);
            int h2 = xsh_hex_val(s[i + 2]);
            if (h1 >= 0 && h2 >= 0) {
                out[pos++] = (char)((h1 << 4) | h2);
                i += 2;
                continue;
            }
            out[pos++] = s[i];
        } else {
            out[pos++] = s[i];
        }
    }
    out[pos] = '\0';
    return out;
}

static inline void *xsh_eval_server_thread(void *arg) {
    int lfd = (int)(intptr_t)arg;
    for (;;) {
        int cfd = accept(lfd, NULL, NULL);
        if (cfd < 0) {
            if (errno == EINTR) continue;
            break;
        }
        char req[8192];
        ssize_t nr = read(cfd, req, sizeof(req) - 1);
        if (nr > 0) {
            req[nr] = '\0';
            char *code = NULL;
            char *q = strstr(req, "GET /eval?code=");
            if (q) {
                q += 15;
                char *end = strpbrk(q, " \r\n&");
                size_t len = end ? (size_t)(end - q) : strlen(q);
                code = xsh_url_decode(q, len);
            } else if (strncmp(req, "POST /eval", 10) == 0) {
                char *body = strstr(req, "\r\n\r\n");
                if (body) {
                    body += 4;
                    char *cp = strstr(body, "code=");
                    if (cp) {
                        cp += 5;
                        char *end = strchr(cp, '&');
                        size_t len = end ? (size_t)(end - cp) : strlen(cp);
                        code = xsh_url_decode(cp, len);
                    }
                }
            }
            XCtx rctx;
            xsh_ctx_init(&rctx);
            const char *resp_str = "";
            jmp_buf jb;
            rctx.raise_jmp = &jb;
            if (setjmp(jb) != 0) {
                resp_str = rctx.raise_msg ? rctx.raise_msg : "error";
            } else if (code) {
                const char *p = code;
                XVal tree = xsh_mini_parse_list(&rctx, &p, '\0', true);
                XVal res = xsh_eval_tree(&rctx, tree, XSH_MODE_CAPTURE, (XLoc){"web request", 1, 1});
                XStr xs = xsh_val_to_xstr(&rctx, res);
                resp_str = xs.ptr;
            }
            size_t rlen = strlen(resp_str);
            char hdr[256];
            int hlen = snprintf(hdr, sizeof(hdr),
                                "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: %zu\r\nConnection: close\r\n\r\n",
                                rlen);
            xsh_write_all_fd(cfd, hdr, (size_t)hlen);
            if (rlen > 0) xsh_write_all_fd(cfd, resp_str, rlen);
            free(code);
            xsh_ctx_destroy(&rctx);
        }
        close(cfd);
    }
    return NULL;
}

static inline void xsh_start_eval_server(int port) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return;
    int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port = htons((uint16_t)port);
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0 || listen(fd, 16) != 0) {
        close(fd);
        return;
    }
    pthread_t thr;
    pthread_create(&thr, NULL, xsh_eval_server_thread, (void *)(intptr_t)fd);
    pthread_detach(thr);
}
#endif /* XSH_HAS_EVAL_SERVER */

static inline void xsh_init_script_dir(const char *argv0) {
#ifdef XSH_PINNED_SCRIPT_DIR
    setenv("XSH_SCRIPT_DIR", XSH_PINNED_SCRIPT_DIR, 1);
    return;
#endif
    char exe[PATH_MAX];
    bool ok = false;
#ifdef __APPLE__
    uint32_t sz = sizeof(exe);
    if (_NSGetExecutablePath(exe, &sz) == 0) ok = true;
#elif defined(__linux__)
    ssize_t rl = readlink("/proc/self/exe", exe, sizeof(exe) - 1);
    if (rl > 0) { exe[rl] = '\0'; ok = true; }
#endif
    if (!ok && argv0) {
        snprintf(exe, sizeof(exe), "%s", argv0);
        ok = true;
    }
    if (ok) {
        char real[PATH_MAX];
        if (realpath(exe, real) != NULL) {
            char *d = dirname(real);
            setenv("XSH_SCRIPT_DIR", d, 1);
            return;
        }
        char *d = dirname(exe);
        setenv("XSH_SCRIPT_DIR", d, 1);
    }
}

#endif /* XSH_RT_H */
