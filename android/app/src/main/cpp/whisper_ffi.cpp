#include <whisper.h>
#include <stdlib.h>
#include <string.h>
#include <sched.h>
#include <filesystem>

typedef struct {
    whisper_context *ctx;
} WhisperHandle;

// Dart FFI looks these up by their plain C names — without extern "C" the
// compiler emits C++-mangled symbols (_Z16whisper_ffi_initPKc) and
// DynamicLibrary.lookup fails with "undefined symbol: whisper_ffi_init".
extern "C" {

WhisperHandle *whisper_ffi_init(const char *model_path) {
    if (!model_path) return NULL;
    whisper_context *ctx = whisper_init_from_file(model_path);
    if (!ctx) return NULL;
    WhisperHandle *h = (WhisperHandle *)malloc(sizeof(WhisperHandle));
    if (!h) {
        whisper_free(ctx);
        return NULL;
    }
    h->ctx = ctx;
    return h;
}

void whisper_ffi_free(WhisperHandle *h) {
    if (!h) return;
    if (h->ctx) whisper_free(h->ctx);
    free(h);
}

int whisper_ffi_transcribe(
    WhisperHandle *h,
    const float *samples,
    int n_samples,
    int n_threads,
    const char *language,
    char ***out_texts,
    int64_t **out_t0,
    int64_t **out_t1,
    int *out_n
) {
    if (!h || !h->ctx || !samples || n_samples <= 0) return -1;
    if (!out_texts || !out_t0 || !out_t1 || !out_n) return -1;

    whisper_full_params params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    params.n_threads = n_threads > 0 ? n_threads : 4;
    params.offset_ms = 0;
    params.language = (language && language[0]) ? language : "auto";
    params.print_special = false;
    params.print_progress = false;
    params.print_realtime = false;
    params.print_timestamps = false;
    params.translate = false;
    params.no_context = true;
    params.single_segment = false;

    int ret = whisper_full(h->ctx, params, samples, n_samples);
    if (ret != 0) return ret;

    int n = whisper_full_n_segments(h->ctx);
    *out_n = n;

    char **texts = (char **)malloc((size_t)n * sizeof(char *));
    int64_t *t0 = (int64_t *)malloc((size_t)n * sizeof(int64_t));
    int64_t *t1 = (int64_t *)malloc((size_t)n * sizeof(int64_t));
    if (!texts || !t0 || !t1) {
        free(texts);
        free(t0);
        free(t1);
        return -2;
    }

    for (int i = 0; i < n; i++) {
        const char *txt = whisper_full_get_segment_text(h->ctx, i);
        size_t len = txt ? strlen(txt) : 0;
        texts[i] = (char *)malloc(len + 1);
        if (txt) memcpy(texts[i], txt, len + 1);
        else texts[i][0] = '\0';
        t0[i] = whisper_full_get_segment_t0(h->ctx, i);
        t1[i] = whisper_full_get_segment_t1(h->ctx, i);
    }

    *out_texts = texts;
    *out_t0 = t0;
    *out_t1 = t1;
    return 0;
}

void whisper_ffi_free_result(char **texts, int64_t *t0, int64_t *t1, int n) {
    if (texts) {
        for (int i = 0; i < n; i++) free(texts[i]);
        free(texts);
    }
    free(t0);
    free(t1);
}

} // extern "C"

// Stub implementations for Apple Neural Engine functions (not available on Android)
// These are called in whisper.cpp but guarded by null checks on ctx_aneforge
// whisper-aneforge.h declares them with extern "C" linkage
extern "C" {

struct whisper_aneforge_context { int dummy; };

struct whisper_aneforge_context *whisper_aneforge_init(const char *path) {
    (void)path;
    return nullptr;
}

void whisper_aneforge_encode(struct whisper_aneforge_context *ctx, int n0, int n1, const float *mel, float *embd) {
    (void)ctx; (void)n0; (void)n1; (void)mel; (void)embd;
}

void whisper_aneforge_free(struct whisper_aneforge_context *ctx) {
    (void)ctx;
}

} // extern "C"

// Stub implementations for dlopen/dlsym/dlerror wrappers used by ggml-backend-dl.cpp
// (excluded from Android build since we don't need dynamic backend loading)
// ggml-backend-reg.cpp calls these with C++ linkage
void *dl_load_library(const std::filesystem::path &path) {
    (void)path;
    return nullptr;
}

void *dl_get_sym(void *handle, const char *name) {
    (void)handle; (void)name;
    return nullptr;
}

const char *dl_error() {
    return "dl not supported on Android";
}
