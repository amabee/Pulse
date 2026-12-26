// Runs one extension in its own QuickJS runtime.
//
// Only text crosses this boundary, as on desktop. The host never gets called
// back: network and log requests queue up here, Dart collects them with
// vx_take and answers with vx_settle.
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "quickjs.h"

#define API __attribute__((visibility("default")))

typedef struct Request {
  int id;
  int kind;  // 0 log, 1 fetch
  char *payload;
  JSValue resolvers[2];
  int taken;
  struct Request *next;
} Request;

typedef struct {
  JSRuntime *rt;
  JSContext *ctx;
  char *source;
  char *result;
  int64_t deadline;  // 0 when idle, -1 when cancelled
  int next_id;
  int logs;
  Request *requests;
  JSValue pending;
} Vm;

static int64_t now_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static int expired(Vm *vm) {
  return vm->deadline != 0 && now_ms() > vm->deadline;
}

static int on_interrupt(JSRuntime *rt, void *opaque) { return expired(opaque); }

static void set_result(Vm *vm, const char *text) {
  free(vm->result);
  vm->result = strdup(text ? text : "");
}

static void take_exception(Vm *vm) {
  JSValue error = JS_GetException(vm->ctx);
  const char *text = JS_ToCString(vm->ctx, error);
  set_result(vm, text ? text : "The extension failed.");
  if (text) JS_FreeCString(vm->ctx, text);
  else JS_FreeValue(vm->ctx, JS_GetException(vm->ctx));
  JS_FreeValue(vm->ctx, error);
}

// The extension's own code is the only thing it can import.
static JSModuleDef *load_module(JSContext *ctx, const char *name, void *opaque) {
  Vm *vm = opaque;
  if (strcmp(name, "vestra:extension") != 0) {
    JS_ThrowReferenceError(ctx, "Cannot resolve module \"%s\".", name);
    return NULL;
  }
  JSValue module = JS_Eval(ctx, vm->source, strlen(vm->source), name,
                           JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY);
  if (JS_IsException(module)) return NULL;
  JSModuleDef *def = JS_VALUE_GET_PTR(module);
  JS_FreeValue(ctx, module);
  return def;
}

static Request *enqueue(Vm *vm, int kind, char *payload) {
  Request *request = calloc(1, sizeof *request);
  request->id = ++vm->next_id;
  request->kind = kind;
  request->payload = payload;
  request->resolvers[0] = request->resolvers[1] = JS_UNDEFINED;
  Request **tail = &vm->requests;
  while (*tail) tail = &(*tail)->next;
  *tail = request;
  return request;
}

static char *arg_text(JSContext *ctx, int argc, JSValueConst *argv, int i) {
  if (i >= argc) return strdup("");
  const char *text = JS_ToCString(ctx, argv[i]);
  if (!text) return NULL;
  char *copy = strdup(text);
  JS_FreeCString(ctx, text);
  return copy;
}

static JSValue native_log(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  Vm *vm = JS_GetContextOpaque(ctx);
  char *text = arg_text(ctx, argc, argv, 1);
  if (!text) return JS_EXCEPTION;
  // Queued text lives outside the extension's memory limit, so cap it.
  if (vm->logs >= 200 || strlen(text) > 4096) {
    free(text);
    return JS_UNDEFINED;
  }
  vm->logs++;
  enqueue(vm, 0, text);
  return JS_UNDEFINED;
}

static JSValue native_fetch(JSContext *ctx, JSValueConst self, int argc, JSValueConst *argv) {
  Vm *vm = JS_GetContextOpaque(ctx);
  int waiting = 0;
  for (Request *r = vm->requests; r; r = r->next) waiting += r->kind == 1;
  if (waiting >= 64) return JS_ThrowRangeError(ctx, "Too many requests at once.");
  char *payload = arg_text(ctx, argc, argv, 0);
  if (!payload) return JS_EXCEPTION;
  JSValue resolvers[2];
  JSValue promise = JS_NewPromiseCapability(ctx, resolvers);
  if (JS_IsException(promise)) {
    free(payload);
    return promise;
  }
  Request *request = enqueue(vm, 1, payload);
  request->resolvers[0] = resolvers[0];
  request->resolvers[1] = resolvers[1];
  return promise;
}

static void drop_request(Vm *vm, Request *request) {
  Request **at = &vm->requests;
  while (*at && *at != request) at = &(*at)->next;
  if (*at) *at = request->next;
  JS_FreeValue(vm->ctx, request->resolvers[0]);
  JS_FreeValue(vm->ctx, request->resolvers[1]);
  free(request->payload);
  free(request);
}

API void vx_free_vm(Vm *vm) {
  JS_UpdateStackTop(vm->rt);
  while (vm->requests) drop_request(vm, vm->requests);
  JS_FreeValue(vm->ctx, vm->pending);
  JS_FreeContext(vm->ctx);
  JS_FreeRuntime(vm->rt);
  free(vm->source);
  free(vm->result);
  free(vm);
}

// Returns the vm. Check vx_result: it is empty when loading worked.
API Vm *vx_new(const char *source, const char *manifest, const char *bootstrap,
               int allow_fetch, int64_t memory_bytes) {
  Vm *vm = calloc(1, sizeof *vm);
  vm->pending = JS_UNDEFINED;
  vm->source = strdup(source);
  set_result(vm, "");
  vm->rt = JS_NewRuntime();
  JS_SetMemoryLimit(vm->rt, memory_bytes);
  JS_SetMaxStackSize(vm->rt, 256 * 1024);
  JS_SetInterruptHandler(vm->rt, on_interrupt, vm);
  JS_SetModuleLoaderFunc(vm->rt, NULL, load_module, vm);
  vm->ctx = JS_NewContext(vm->rt);
  JS_SetContextOpaque(vm->ctx, vm);

  JSContext *ctx = vm->ctx;
  JSValue global = JS_GetGlobalObject(ctx);
  JS_SetPropertyStr(ctx, global, "__nativeLog", JS_NewCFunction(ctx, native_log, "log", 2));
  if (allow_fetch)
    JS_SetPropertyStr(ctx, global, "__nativeFetch", JS_NewCFunction(ctx, native_fetch, "fetch", 1));
  JS_SetPropertyStr(ctx, global, "__manifest",
                    JS_ParseJSON(ctx, manifest, strlen(manifest), "manifest"));
  JS_FreeValue(ctx, global);

  vm->deadline = now_ms() + 10000;
  JSValue loaded = JS_Eval(ctx, bootstrap, strlen(bootstrap), "vestra:bootstrap", JS_EVAL_TYPE_MODULE);
  if (JS_IsException(loaded)) {
    take_exception(vm);
  } else if (JS_PromiseState(ctx, loaded) == JS_PROMISE_REJECTED) {
    JS_Throw(ctx, JS_PromiseResult(ctx, loaded));
    take_exception(vm);
  }
  JS_FreeValue(ctx, loaded);
  vm->deadline = 0;
  return vm;
}

API const char *vx_result(Vm *vm) { return vm->result; }

API void vx_cancel(Vm *vm) { if (vm->deadline) vm->deadline = -1; }

// Starts __vestra[entry](a, b). Poll with vx_pump.
API void vx_call(Vm *vm, const char *entry, const char *a, const char *b, int timeout_ms) {
  JSContext *ctx = vm->ctx;
  JS_UpdateStackTop(vm->rt);
  JS_FreeValue(ctx, vm->pending);
  vm->logs = 0;
  vm->deadline = now_ms() + timeout_ms;
  JSValue global = JS_GetGlobalObject(ctx);
  JSValue api = JS_GetPropertyStr(ctx, global, "__vestra");
  JSValue fn = JS_GetPropertyStr(ctx, api, entry);
  JSValue args[2] = {JS_NewString(ctx, a), JS_NewString(ctx, b)};
  vm->pending = JS_Call(ctx, fn, api, 2, args);
  JS_FreeValue(ctx, args[0]);
  JS_FreeValue(ctx, args[1]);
  JS_FreeValue(ctx, fn);
  JS_FreeValue(ctx, api);
  JS_FreeValue(ctx, global);
}

static int finish(Vm *vm, int state) {
  JS_FreeValue(vm->ctx, vm->pending);
  vm->pending = JS_UNDEFINED;
  vm->deadline = 0;
  return state;
}

// 0 waiting, 1 done, 2 failed. The text is in vx_result for 1 and 2.
API int vx_pump(Vm *vm) {
  JSContext *ctx = vm->ctx, *job;
  JS_UpdateStackTop(vm->rt);
  if (JS_IsException(vm->pending)) {
    take_exception(vm);
    return finish(vm, 2);
  }
  int ran;
  while (!expired(vm) && (ran = JS_ExecutePendingJob(vm->rt, &job)) != 0) {
    if (ran < 0) {
      take_exception(vm);
      return finish(vm, 2);
    }
  }
  JSPromiseStateEnum state = JS_PromiseState(ctx, vm->pending);
  if (state == JS_PROMISE_FULFILLED || state == JS_PROMISE_REJECTED) {
    JSValue value = JS_PromiseResult(ctx, vm->pending);
    const char *text = JS_ToCString(ctx, value);
    set_result(vm, text ? text : "The extension ran out of memory.");
    if (text) JS_FreeCString(ctx, text);
    else JS_FreeValue(ctx, JS_GetException(ctx));
    JS_FreeValue(ctx, value);
    return finish(vm, state == JS_PROMISE_FULFILLED && text ? 1 : 2);
  }
  if (expired(vm)) {
    set_result(vm, "The extension took too long.");
    return finish(vm, 2);
  }
  return 0;
}

// Next queued request, or 0. Its text stays valid until it is settled.
API int vx_take(Vm *vm, int *kind, const char **payload) {
  for (Request *r = vm->requests; r; r = r->next) {
    if (r->taken) continue;
    r->taken = 1;
    *kind = r->kind;
    *payload = r->payload;
    return r->id;
  }
  return 0;
}

API void vx_settle(Vm *vm, int id, int ok, const char *text) {
  JS_UpdateStackTop(vm->rt);
  for (Request *r = vm->requests; r; r = r->next) {
    if (r->id != id) continue;
    if (r->kind == 1) {
      JSValue value = JS_NewString(vm->ctx, text);
      JSValue out = JS_Call(vm->ctx, r->resolvers[ok ? 0 : 1], JS_UNDEFINED, 1, &value);
      JS_FreeValue(vm->ctx, out);
      JS_FreeValue(vm->ctx, value);
    }
    drop_request(vm, r);
    return;
  }
}
