# Gson reflects over catalog/state/download DTOs. R8 renamed/merged them in the
# 1.5.0 release build and /v1/models failed with
# "Abstract classes can't be instantiated! Class name: jm".
# The plugin is small, so keep its whole namespace and annotation metadata.
-keepattributes Signature
-keepattributes *Annotation*
-keep class com.dshmobile.modelruntime.** { *; }
-dontwarn com.dshmobile.modelruntime.**
