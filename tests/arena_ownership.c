#include "xsh_rt.h"

static int failures;

#define CHECK(test, condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "%s: line %d expected %s\n", test, __LINE__, #condition); \
        ++failures; \
    } \
} while (0)

static XVal pair(XCtx *ctx, XVal first, XVal second) {
    XVal *items = xarena_alloc(&ctx->arena, 2 * sizeof(*items));
    items[0] = first;
    items[1] = second;
    return xval_from_xlist((XList){items, 2});
}

static XVal closure(XCtx *ctx, XVal capture) {
    XVal *captures = xarena_alloc(&ctx->arena, sizeof(*captures));
    *captures = capture;
    XClosure *body = xarena_alloc(&ctx->arena, sizeof(*body));
    *body = (XClosure){.n_caps = 1, .caps = captures};
    return xval_from_closure(body);
}

enum transfer { LOOP, GENERIC_RETURN, TYPED_RETURN };
static const char *const operation[] = {"tail loop", "generic return", "typed return"};

static XVal transfer(XCtx *ctx, XArena *caller, XVal value, enum transfer how) {
    if (how == LOOP) {
        xarena_step_loop(ctx, &value, 1);
        return value;
    }
    if (how == GENERIC_RETURN) return xarena_finish_val(ctx, caller, value);
    switch (value.tag) {
        case XTAG_LIST:
            return xval_from_xlist(xarena_finish_list(ctx, caller, (XList){value.as.list, value.len}));
        case XTAG_INTLIST:
            return xval_from_xintlist(xarena_finish_intlist(ctx, caller, (XIntList){value.as.ilist, value.len}));
        case XTAG_STR:
            return xval_from_xstr(xarena_finish_str(ctx, caller, (XStr){value.as.str, value.len, 0}));
        case XTAG_CLOSURE:
            return xval_from_closure(xarena_finish_clos(ctx, caller, value.as.clos));
        default:
            fprintf(stderr, "test has no typed return for tag %d\n", value.tag);
            exit(2);
    }
}

static XArena enter_frame(XCtx *ctx) {
    XArena caller = ctx->arena;
    ctx->arena = (XArena){0};
    return caller;
}

static void finish_test(XCtx *ctx, XArena *caller, enum transfer how) {
    if (how == LOOP) xarena_finish_void(ctx, caller);
    xsh_ctx_destroy(ctx);
}

static void caller_value(enum transfer how, bool use_closure) {
    const char *name = operation[how];
    XCtx ctx;
    xsh_ctx_init(&ctx);
    XVal text = xval_str_arena(&ctx, "caller", 6);
    XVal original = use_closure ? closure(&ctx, text) : pair(&ctx, text, xval_int(42));
    XArena caller = enter_frame(&ctx);
    (void)xval_str_arena(&ctx, "temporary", 9);
    XVal result = transfer(&ctx, &caller, original, how);
    CHECK(name, result.tag == original.tag);
    if (use_closure) {
        CHECK(name, result.as.clos == original.as.clos);
        CHECK(name, result.as.clos->caps[0].as.str == text.as.str);
    } else {
        CHECK(name, result.as.list == original.as.list);
        CHECK(name, result.as.list[0].as.str == text.as.str);
    }
    if (how == LOOP) CHECK(name, ctx.arena.head == NULL);
    finish_test(&ctx, &caller, how);
}

static void mixed_value(enum transfer how, bool use_closure) {
    const char *name = operation[how];
    XCtx ctx;
    xsh_ctx_init(&ctx);
    XVal caller_text = xval_str_arena(&ctx, "persistent", 10);
    XVal caller_list = pair(&ctx, caller_text, xval_int(42));
    XArena caller = enter_frame(&ctx);
    XVal child_text = xval_str_arena(&ctx, "child", 5);
    XVal child_pair = pair(&ctx, caller_text, child_text);
    XVal mixed = pair(&ctx, caller_list, child_pair);
    XVal original = use_closure ? closure(&ctx, mixed) : mixed;
    XVal result = transfer(&ctx, &caller, original, how);
    if (use_closure) {
        CHECK(name, xarena_ptr_in_arena(&ctx.arena, result.as.clos));
        CHECK(name, xarena_ptr_in_arena(&ctx.arena, result.as.clos->caps));
        result = result.as.clos->caps[0];
    }
    CHECK(name, xarena_ptr_in_arena(&ctx.arena, result.as.list));
    CHECK(name, result.as.list[0].as.list == caller_list.as.list);
    CHECK(name, result.as.list[0].as.list[1].as.i == 42);
    XVal nested = result.as.list[1];
    CHECK(name, xarena_ptr_in_arena(&ctx.arena, nested.as.list));
    CHECK(name, nested.as.list[0].as.str == caller_text.as.str);
    CHECK(name, xarena_ptr_in_arena(&ctx.arena, nested.as.list[1].as.str));
    CHECK(name, strcmp(nested.as.list[1].as.str, "child") == 0);
    finish_test(&ctx, &caller, how);
}

static uintptr_t storage(XVal value) {
    switch (value.tag) {
        case XTAG_LIST:    return (uintptr_t)value.as.list;
        case XTAG_INTLIST: return (uintptr_t)value.as.ilist;
        case XTAG_STR:     return (uintptr_t)value.as.str;
        default: fprintf(stderr, "test has no storage for tag %d\n", value.tag); exit(2);
    }
}

static void empty_view(enum transfer how, XTag tag, bool at_end, bool local) {
    char name[80];
    const char *kind = tag == XTAG_LIST ? "list" : tag == XTAG_INTLIST ? "integer list" : "string";
    snprintf(name, sizeof(name), "%s empty %s %s at %s", operation[how], local ? "local" : "caller",
             kind, at_end ? "end" : "interior");
    XCtx ctx;
    xsh_ctx_init(&ctx);
    unsigned char *parent_bytes = xarena_alloc(&ctx.arena, 64);
    XArena caller = enter_frame(&ctx);
    unsigned char *child_bytes = xarena_alloc(&ctx.arena, 64);
    unsigned char *bytes = local ? child_bytes : parent_bytes;
    unsigned char *start = bytes + (at_end ? 64 : 32);
    XVal empty;
    if (tag == XTAG_LIST) empty = xval_from_xlist((XList){(XVal *)start, 0});
    else if (tag == XTAG_INTLIST) empty = xval_from_xintlist((XIntList){(int64_t *)start, 0});
    else empty = xval_str_static((char *)start, 0);

    uintptr_t address = (uintptr_t)start;
    uintptr_t retiring = (uintptr_t)child_bytes;
    XVal result = transfer(&ctx, &caller, empty, how);
    CHECK(name, result.tag == tag && result.len == 0);
    CHECK(name, storage(result) < retiring || storage(result) > retiring + 64);
    if (!local) CHECK(name, storage(result) == address);
    if (tag == XTAG_LIST || tag == XTAG_INTLIST) {
        XVal sliced = xsh_lrange(&ctx, result, xval_int(0), xval_int(0), (XLoc){0});
        CHECK(name, sliced.tag == tag && sliced.len == 0);
    }
    finish_test(&ctx, &caller, how);
}

static void static_value(enum transfer how) {
    static const XVal literals[] = {{.tag = XTAG_INT, .as.i = 33}};
    XCtx ctx;
    xsh_ctx_init(&ctx);
    XArena caller = enter_frame(&ctx);
    (void)xval_str_arena(&ctx, "temporary", 9);
    XVal result = transfer(&ctx, &caller, xval_from_xlist((XList){literals, 1}), how);
    CHECK(operation[how], result.as.list == literals);
    CHECK(operation[how], result.as.list[0].as.i == 33);
    finish_test(&ctx, &caller, how);
}

enum error_origin { CALLER_ERROR, LOCAL_ERROR, LOCAL_ERROR_CALLER_MESSAGE };

static void return_error(bool pending, enum error_origin origin) {
    const char *name = pending ? "pending error" : "returned error";
    XCtx ctx;
    xsh_ctx_init(&ctx);
    const char *parent_file = xarena_strdup(&ctx.arena, "parent.xsh", 10);
    XVal parent_error = xval_error(&ctx, (XLoc){parent_file, 7, 9}, "parent message");
    XArena caller = enter_frame(&ctx);
    const char *child_file = xarena_strdup(&ctx.arena, "child.xsh", 9);
    XVal error = parent_error;
    if (origin != CALLER_ERROR) {
        error = xval_error(&ctx, (XLoc){child_file, 7, 9}, "child message");
        if (origin == LOCAL_ERROR_CALLER_MESSAGE) error.as.err->msg = parent_error.as.err->msg;
    }
    XError *result;
    if (pending) {
        ctx.pending_err = error.as.err;
        xarena_finish_err(&ctx, &caller);
        result = ctx.pending_err;
    } else {
        XVal returned = xarena_finish_val(&ctx, &caller, error);
        CHECK(name, returned.tag == XTAG_ERROR);
        result = returned.as.err;
    }
    CHECK(name, ctx.arena.head == caller.head);
    CHECK(name, xarena_ptr_in_arena(&ctx.arena, result));
    CHECK(name, result->loc.line == 7 && result->loc.col == 9);
    if (origin == CALLER_ERROR) {
        CHECK(name, result == parent_error.as.err);
        CHECK(name, result->loc.file == parent_file);
    } else {
        CHECK(name, xarena_ptr_in_arena(&ctx.arena, result->loc.file));
        CHECK(name, strcmp(result->loc.file, "child.xsh") == 0);
    }
    if (origin == LOCAL_ERROR) {
        CHECK(name, xarena_ptr_in_arena(&ctx.arena, result->msg));
        CHECK(name, strcmp(result->msg, "child message") == 0);
    } else {
        CHECK(name, result->msg == parent_error.as.err->msg);
    }
    xsh_ctx_destroy(&ctx);
}

static void single_byte_substrings(void) {
    XCtx ctx;
    xsh_ctx_init(&ctx);
    XArenaMark before = xarena_mark(&ctx.arena);
    for (unsigned int byte = 0; byte < 256; ++byte) {
        unsigned char input[] = {byte, byte, 0};
        XStr text = {(const char *)input, 2, 1};
        XStr first = xsh_substr(&ctx, text, -1, 1);
        XStr last = xsh_substr(&ctx, text, 1, INT64_MAX);
        input[0] = input[1] = 0;
        CHECK("single-byte substring", first.len == 1 && last.len == 1);
        CHECK("single-byte substring", first.is_sym == 0 && last.is_sym == 0);
        CHECK("single-byte substring", (unsigned char)first.ptr[0] == byte && (unsigned char)last.ptr[0] == byte);
        CHECK("single-byte substring", first.ptr[1] == 0 && last.ptr[1] == 0);
    }
    CHECK("single-byte substring", ctx.arena.cur == before.chunk && ctx.arena.cur->used == before.used);
    XStr text = {"a\0b", 3, 0};
    XStr two = xsh_substr(&ctx, text, 1, 2);
    CHECK("multi-byte substring", two.len == 2 && memcmp(two.ptr, "\0b\0", 3) == 0);
    CHECK("empty substring", xsh_substr(&ctx, text, 3, 1).len == 0 && xsh_substr(&ctx, text, 0, 0).len == 0);
    xsh_ctx_destroy(&ctx);
}

int main(void) {
    single_byte_substrings();
    for (enum transfer how = LOOP; how <= TYPED_RETURN; ++how) {
        caller_value(how, false);
        caller_value(how, true);
        mixed_value(how, false);
        mixed_value(how, true);
        static_value(how);
        const XTag views[] = {XTAG_LIST, XTAG_INTLIST, XTAG_STR};
        for (size_t i = 0; i < sizeof(views) / sizeof(views[0]); ++i) {
            empty_view(how, views[i], false, true);
            empty_view(how, views[i], true, true);
            empty_view(how, views[i], false, false);
            empty_view(how, views[i], true, false);
        }
    }
    for (enum error_origin origin = CALLER_ERROR; origin <= LOCAL_ERROR_CALLER_MESSAGE; ++origin) {
        return_error(false, origin);
        return_error(true, origin);
    }
    if (failures) fprintf(stderr, "%d arena ownership checks failed\n", failures);
    return failures != 0;
}
