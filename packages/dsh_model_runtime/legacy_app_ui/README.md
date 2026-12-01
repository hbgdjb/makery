# Legacy app UI (not compiled)

The local-model settings page was moved here when the on-device GGUF module
was temporarily removed from the DSH Mobile app build (2026-11-28).

It still imports `AppController` and app theme widgets, so it is reference
material only. Restore it into `app/lib/features/models/` together with the
`dsh_model_runtime` dependency and the other integration points when the
local-model feature is brought back.
