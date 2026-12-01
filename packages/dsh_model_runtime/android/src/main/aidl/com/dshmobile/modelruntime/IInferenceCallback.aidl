package com.dshmobile.modelruntime;

/** Streaming callbacks from the :inference process, encoded as JSON. */
oneway interface IInferenceCallback {
    void onEvent(String eventJson);
}
