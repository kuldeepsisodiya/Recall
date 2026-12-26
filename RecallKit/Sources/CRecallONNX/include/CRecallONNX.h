#ifndef CRECALLONNX_H
#define CRECALLONNX_H
#include <stddef.h>
#include <stdint.h>

/// A small C surface over ONNX Runtime: load a model, run it, read one float output.
typedef struct RecallONNXModel RecallONNXModel;

typedef struct {
    const char *_Nonnull name;
    /// Float32 when `isInt64` is 0.
    int isInt64;
    const void *_Nonnull data;
    size_t byteCount;
    const int64_t *_Nonnull shape;
    size_t rank;
} RecallONNXInput;

typedef struct {
    float *_Nullable data;
    size_t count;
    int64_t shape[8];
    size_t rank;
} RecallONNXOutput;

/// Both return NULL / nonzero on failure and write a message to `error`.
RecallONNXModel *_Nullable recall_onnx_open(const char *_Nonnull path, int threads, char *_Nonnull error, size_t errorSize);
int recall_onnx_run(RecallONNXModel *_Nonnull model, const RecallONNXInput *_Nonnull inputs, size_t inputCount,
                    const char *_Nonnull outputName, RecallONNXOutput *_Nonnull output, char *_Nonnull error, size_t errorSize);
void recall_onnx_free_output(RecallONNXOutput *_Nonnull output);
void recall_onnx_close(RecallONNXModel *_Nullable model);
/// Call before the process exits. Waits for a load or run in progress; later calls fail safely.
void recall_onnx_shutdown(void);
#endif
