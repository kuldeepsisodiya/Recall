#include "CRecallONNX.h"
#include <onnxruntime_c_api.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAX_INPUTS 16

struct RecallONNXModel {
    const OrtApi *api;
    OrtEnv *env;
    OrtSession *session;
    OrtMemoryInfo *memory;
};

/// Records and releases a failed status. Returns 1 when there was one.
static int failed(const OrtApi *api, OrtStatus *status, char *error, size_t size) {
    if (!status) return 0;
    snprintf(error, size, "%s", api->GetErrorMessage(status));
    api->ReleaseStatus(status);
    return 1;
}

RecallONNXModel *recall_onnx_open(const char *path, int threads, char *error, size_t size) {
    // The pinned build has no telemetry; this keeps it off if the runtime is ever upgraded.
    setenv("ORT_DISABLE_TELEMETRY", "1", 1);
    const OrtApi *api = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    if (!api) { snprintf(error, size, "Unsupported ONNX Runtime version"); return NULL; }
    RecallONNXModel *model = calloc(1, sizeof(*model));
    if (!model) { snprintf(error, size, "Out of memory"); return NULL; }
    model->api = api;
    OrtSessionOptions *options = NULL;
    int bad = failed(api, api->CreateEnv(ORT_LOGGING_LEVEL_ERROR, "Recall", &model->env), error, size)
        || failed(api, api->DisableTelemetryEvents(model->env), error, size)
        || failed(api, api->CreateSessionOptions(&options), error, size)
        || failed(api, api->SetIntraOpNumThreads(options, threads), error, size)
        || failed(api, api->CreateSession(model->env, path, options, &model->session), error, size)
        || failed(api, api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &model->memory), error, size);
    if (options) api->ReleaseSessionOptions(options);
    if (bad) { recall_onnx_close(model); return NULL; }
    return model;
}

int recall_onnx_run(RecallONNXModel *model, const RecallONNXInput *inputs, size_t inputCount,
                    const char *outputName, RecallONNXOutput *output, char *error, size_t size) {
    const OrtApi *api = model->api;
    memset(output, 0, sizeof(*output));
    if (inputCount > MAX_INPUTS) { snprintf(error, size, "Too many inputs"); return 1; }
    OrtValue *values[MAX_INPUTS] = {0};
    const char *names[MAX_INPUTS] = {0};
    OrtValue *result = NULL;
    OrtTensorTypeAndShapeInfo *info = NULL;
    int bad = 0;
    for (size_t i = 0; i < inputCount && !bad; i++) {
        names[i] = inputs[i].name;
        // ONNX Runtime only reads input buffers; its signature just isn't const.
        bad = failed(api, api->CreateTensorWithDataAsOrtValue(
            model->memory, (void *)inputs[i].data, inputs[i].byteCount, inputs[i].shape, inputs[i].rank,
            inputs[i].isInt64 ? ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64 : ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &values[i]), error, size);
    }
    bad = bad || failed(api, api->Run(model->session, NULL, names, (const OrtValue *const *)values, inputCount, &outputName, 1, &result), error, size)
        || failed(api, api->GetTensorTypeAndShape(result, &info), error, size);
    if (!bad) {
        ONNXTensorElementDataType type = ONNX_TENSOR_ELEMENT_DATA_TYPE_UNDEFINED;
        float *data = NULL;
        bad = failed(api, api->GetTensorElementType(info, &type), error, size)
            || failed(api, api->GetDimensionsCount(info, &output->rank), error, size);
        if (!bad && (type != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT || output->rank > 8)) {
            snprintf(error, size, "Unexpected output type");
            bad = 1;
        }
        bad = bad || failed(api, api->GetDimensions(info, output->shape, output->rank), error, size)
            || failed(api, api->GetTensorShapeElementCount(info, &output->count), error, size)
            || failed(api, api->GetTensorMutableData(result, (void **)&data), error, size);
        if (!bad && output->count) {
            output->data = malloc(output->count * sizeof(float));
            if (output->data) memcpy(output->data, data, output->count * sizeof(float));
            else { snprintf(error, size, "Out of memory"); bad = 1; }
        }
    }
    if (info) api->ReleaseTensorTypeAndShapeInfo(info);
    if (result) api->ReleaseValue(result);
    for (size_t i = 0; i < inputCount; i++) if (values[i]) api->ReleaseValue(values[i]);
    return bad;
}

void recall_onnx_free_output(RecallONNXOutput *output) { free(output->data); output->data = NULL; output->count = 0; }

void recall_onnx_close(RecallONNXModel *model) {
    if (!model) return;
    if (model->memory) model->api->ReleaseMemoryInfo(model->memory);
    if (model->session) model->api->ReleaseSession(model->session);
    if (model->env) model->api->ReleaseEnv(model->env);
    free(model);
}
