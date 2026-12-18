// A style's layout.js run as the menu runs it (menu/source/style.cpp, StyleScript): the same QuickJS-ng, the same limits
// (32 MB of memory, a 256 KB stack, a time budget a call), for the layout editor's preview. What goes in and out is JSON:
// the ctx the menu gives layout(ctx), and the array of items it returns.

#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "quickjs/quickjs.h"

#if defined(_WIN32)
#define NXJS_API __declspec(dllexport)
#else
#define NXJS_API __attribute__((visibility("default")))
#endif

typedef struct {
    JSRuntime* rt;
    JSContext* ctx;
    JSValue layout;
    double deadline; // (seconds, of now_s)
    char* said;      // (the last answer: an error, or the items as JSON)
} Nxjs;

static double now_s(void) {
    struct timespec t;
    timespec_get(&t, TIME_UTC);
    return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

static int interrupt(JSContext* ctx, void* opaque) {
    (void)ctx;
    return now_s() > ((Nxjs*)opaque)->deadline ? 1 : 0;
}

static const char* say(Nxjs* h, const char* text, size_t len) {
    free(h->said);
    h->said = (char*)malloc(len + 1);
    if (!h->said) {
        return "out of memory";
    }
    memcpy(h->said, text, len);
    h->said[len] = 0;
    return h->said;
}

static const char* say_exception(Nxjs* h) {
    JSValue e = JS_GetException(h->ctx);
    const char* s = JS_ToCString(h->ctx, e);
    char buf[4096];
    size_t n = 0;
    buf[0] = 0;
    if (s) {
        n = strlen(s);
        if (n > sizeof buf - 1) n = sizeof buf - 1;
        memcpy(buf, s, n);
        buf[n] = 0;
    }
    JS_FreeCString(h->ctx, s);
    JSValue stack = JS_GetPropertyStr(h->ctx, e, "stack");
    if (JS_IsString(stack)) {
        const char* st = JS_ToCString(h->ctx, stack);
        if (st && *st && n + 4 < sizeof buf) {
            size_t m = strlen(st);
            if (m > sizeof buf - n - 4) m = sizeof buf - n - 4;
            buf[n++] = ' ';
            buf[n++] = '(';
            memcpy(buf + n, st, m);
            n += m;
            buf[n++] = ')';
            buf[n] = 0;
        }
        JS_FreeCString(h->ctx, st);
    }
    JS_FreeValue(h->ctx, stack);
    JS_FreeValue(h->ctx, e);
    for (size_t i = 0; i < n; ++i) {
        if (buf[i] == '\n') buf[i] = ' ';
    }
    return say(h, n ? buf : "an error", n ? n : 8);
}

NXJS_API void* nxjs_new(void) {
    Nxjs* h = (Nxjs*)calloc(1, sizeof(Nxjs));
    if (!h) return NULL;
    h->rt = JS_NewRuntime();
    JS_SetMemoryLimit(h->rt, 32u << 20);
    JS_SetMaxStackSize(h->rt, 256u << 10);
    JS_SetInterruptHandler(h->rt, interrupt, h);
    h->ctx = JS_NewContext(h->rt);
    h->layout = JS_UNDEFINED;
    return h;
}

NXJS_API void nxjs_free(void* p) {
    Nxjs* h = (Nxjs*)p;
    if (!h) return;
    JS_FreeValue(h->ctx, h->layout);
    JS_FreeContext(h->ctx);
    JS_FreeRuntime(h->rt);
    free(h->said);
    free(h);
}

/// The file evaluated once (500 ms, as the menu allows): NULL when it defines layout(ctx), else what was wrong.
NXJS_API const char* nxjs_load(void* p, const char* source, const char* name, int budget_ms) {
    Nxjs* h = (Nxjs*)p;
    h->deadline = now_s() + budget_ms / 1000.0;
    JSValue r = JS_Eval(h->ctx, source, strlen(source), name, JS_EVAL_TYPE_GLOBAL);
    if (JS_IsException(r)) {
        return say_exception(h);
    }
    JS_FreeValue(h->ctx, r);
    JSValue global = JS_GetGlobalObject(h->ctx);
    JS_FreeValue(h->ctx, h->layout);
    h->layout = JS_GetPropertyStr(h->ctx, global, "layout");
    JS_FreeValue(h->ctx, global);
    if (!JS_IsFunction(h->ctx, h->layout)) {
        const char* m = "missing layout(ctx) function";
        return say(h, m, strlen(m));
    }
    return NULL;
}

/// layout(ctx) called once: `*ok` 1 and the items as JSON, or 0 and what was wrong ("interrupted" when it took too long).
NXJS_API const char* nxjs_layout(void* p, const char* ctx_json, int budget_ms, int* ok) {
    Nxjs* h = (Nxjs*)p;
    *ok = 0;
    if (!JS_IsFunction(h->ctx, h->layout)) {
        const char* m = "no layout script loaded";
        return say(h, m, strlen(m));
    }
    JSValue arg = JS_ParseJSON(h->ctx, ctx_json, strlen(ctx_json), "<ctx>");
    if (JS_IsException(arg)) {
        return say_exception(h);
    }
    h->deadline = now_s() + budget_ms / 1000.0;
    JSValue r = JS_Call(h->ctx, h->layout, JS_UNDEFINED, 1, &arg);
    JS_FreeValue(h->ctx, arg);
    if (JS_IsException(r)) {
        return say_exception(h);
    }
    if (!JS_IsArray(r)) {
        JS_FreeValue(h->ctx, r);
        const char* m = "layout(ctx) did not return an array";
        return say(h, m, strlen(m));
    }
    h->deadline = now_s() + 1.0; // (writing it out isn't the layout's time)
    JSValue text = JS_JSONStringify(h->ctx, r, JS_UNDEFINED, JS_UNDEFINED);
    JS_FreeValue(h->ctx, r);
    if (JS_IsException(text)) {
        return say_exception(h);
    }
    size_t len = 0;
    const char* s = JS_ToCStringLen(h->ctx, &len, text);
    const char* out = say(h, s ? s : "[]", s ? len : 2);
    JS_FreeCString(h->ctx, s);
    JS_FreeValue(h->ctx, text);
    *ok = 1;
    return out;
}
