package com.dshmobile.modelruntime;

import com.dshmobile.modelruntime.IInferenceCallback;

/**
 * Contract between the main process ModelManager and the :inference process.
 *
 * Payloads are JSON strings; model bytes never cross Binder. The v1
 * implementation is a stub that reports ENGINE_NOT_INSTALLED. LlamaEngine and
 * DiffusionEngine will implement this same interface later.
 */
interface IInferenceService {
    String load(String modelId, String modelPath, String optionsJson);
    String generate(String requestJson, IInferenceCallback callback);
    void cancel(String jobId);
    void unload();
    String status();
}
