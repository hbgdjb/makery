package com.dshmobile.dsh_mobile.runtime

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import org.json.JSONArray
import org.json.JSONObject
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Flutter bridge for installing, starting, and inspecting the local runtime. */
object RuntimeChannel {
    const val NAME = "dsh_mobile/runtime"

    private fun normalizedBase(raw: String): String = ModelEndpoints.normalizeBase(raw)

    /** Stable slot used to isolate credentials for one endpoint/protocol. */
    private fun providerSlot(config: JSONObject): String = ModelEndpoints.providerSlot(
        config.optString("preset"),
        config.optString("api"),
        config.optString("baseURL"),
    )

    private fun legacyProviderSlot(config: JSONObject): String =
        ModelEndpoints.legacyProviderSlot(
            config.optString("preset"),
            config.optString("api"),
            config.optString("baseURL"),
        )

    private fun slotKey(slot: String) = "model_key_$slot"
    private fun slotSearchKey(slot: String) = "search_key_$slot"
    private fun slotTimeKey(slot: String) = "model_key_time_$slot"

    /**
     * Special-edition builds carry a local-only asset that pins the provider,
     * endpoint and model subset. The asset never exists in the standard APK.
     */
    private fun specialEditionAsset(activity: Activity): JSONObject? {
        return try {
            activity.assets.open("special-edition.json").bufferedReader(Charsets.UTF_8).use { reader ->
                JSONObject(reader.readText())
            }
        } catch (_: Throwable) {
            null
        }
    }

    private data class SpecialProvider(
        val id: String,
        val name: String,
        val baseURL: String,
        val api: String,
        val apiKey: String,
        val maxTokens: Long,
        val models: List<Pair<String, String>>,
        val contextWindow: Long = 0L,
    )

    private fun specialModels(raw: JSONArray?): List<Pair<String, String>> {
        val result = mutableListOf<Pair<String, String>>()
        if (raw == null) return result
        for (index in 0 until raw.length()) {
            when (val item = raw.opt(index)) {
                is JSONObject -> {
                    val id = item.optString("id").trim()
                    val label = item.optString("label").trim().ifEmpty { id }
                    if (id.isNotEmpty() && result.none { it.first == id }) {
                        result.add(id to label)
                    }
                }
                is String -> {
                    val id = item.trim()
                    if (id.isNotEmpty() && result.none { it.first == id }) {
                        result.add(id to id)
                    }
                }
            }
        }
        return result
    }

    private fun specialEditionProviders(config: JSONObject): List<SpecialProvider> {
        val result = mutableListOf<SpecialProvider>()
        val rawProviders = config.optJSONArray("providers")
        if (rawProviders != null) {
            for (index in 0 until rawProviders.length()) {
                val item = rawProviders.optJSONObject(index) ?: continue
                val id = item.optString("id").trim().ifEmpty { "provider-$index" }
                val models = specialModels(item.optJSONArray("models"))
                if (models.isEmpty()) continue
                result.add(
                    SpecialProvider(
                        id = id,
                        name = item.optString("name", id).trim().ifEmpty { id },
                        baseURL = normalizedBase(item.optString("baseURL")),
                        api = item.optString("api", "openai-completions").trim().ifEmpty { "openai-completions" },
                        apiKey = item.optString("apiKey").trim(),
                        maxTokens = item.optLong("maxTokens", 0L),
                        models = models,
                        contextWindow = item.optLong("contextWindow", 0L),
                    ),
                )
            }
        }
        if (result.isEmpty()) {
            val models = specialModels(config.optJSONArray("models"))
            if (models.isNotEmpty()) {
                val id = config.optString("provider", "open-design").trim().ifEmpty { "open-design" }
                result.add(
                    SpecialProvider(
                        id = id,
                        name = config.optString("name", "Open Design").trim().ifEmpty { "Open Design" },
                        baseURL = normalizedBase(config.optString("baseURL")),
                        api = config.optString("api", "openai-completions").trim().ifEmpty { "openai-completions" },
                        apiKey = config.optString("apiKey").trim(),
                        maxTokens = config.optLong("maxTokens", 0L),
                        models = models,
                        contextWindow = config.optLong("contextWindow", 0L),
                    ),
                )
            }
        }
        return result
    }

    /** Public view for Flutter; deliberately omits every embedded API key. */
    private fun specialEditionInfo(config: JSONObject): Map<String, Any> {
        val providers = specialEditionProviders(config)
        if (providers.isEmpty()) return mapOf("enabled" to false)
        val providerPayload = providers.map { provider ->
            mapOf(
                "id" to provider.id,
                "name" to provider.name,
                "baseURL" to provider.baseURL,
                "api" to provider.api,
                "keyConfigured" to provider.apiKey.isNotEmpty(),
                "models" to provider.models.map { (id, label) ->
                    mapOf("id" to id, "label" to label)
                },
            )
        }
        val models = providers.flatMap { provider ->
            provider.models.map { (id, label) ->
                mapOf(
                    "id" to id,
                    "label" to label,
                    "providerId" to provider.id,
                    "providerName" to provider.name,
                    "baseURL" to provider.baseURL,
                    "api" to provider.api,
                )
            }
        }
        val ids = providers.flatMap { provider -> provider.models.map { it.first } }
        val configuredDefault = config.optString("defaultModel").trim()
        val defaultModel = configuredDefault.takeIf { ids.contains(it) } ?: ids.firstOrNull().orEmpty()
        return mapOf(
            "enabled" to true,
            "appLabel" to config.optString("appLabel", "MAKERY 特别版"),
            "providers" to providerPayload,
            "models" to models,
            "defaultModel" to defaultModel,
            "keyConfigured" to providers.all { it.apiKey.isNotEmpty() },
        )
    }

    private fun applySpecialProvider(
        activity: Activity,
        runtime: DshRuntime,
        provider: SpecialProvider,
        model: String,
        vision: Boolean = true,
    ): Boolean {
        if (provider.apiKey.isEmpty()) return false
        if (provider.models.none { it.first == model }) return false
        if (provider.baseURL.isEmpty()) return false
        val modelConfig = JSONObject()
            .put("preset", provider.id)
            .put("name", provider.name)
            .put("baseURL", provider.baseURL)
            .put("api", provider.api)
            .put("model", model)
            .put("modelsSource", "builtin")
            .put("reuseModelKeyForSearch", false)
            .put("vision", vision)
        if (provider.contextWindow > 0) {
            modelConfig.put("contextWindow", provider.contextWindow)
        }
        val modelArray = JSONArray()
        provider.models.forEach { (id, label) ->
            val entry = JSONObject().put("id", id).put("name", label)
            if (provider.maxTokens > 0) entry.put("maxTokens", provider.maxTokens)
            modelArray.put(entry)
        }
        modelConfig.put("models", modelArray)
        val slot = providerSlot(modelConfig)
        modelConfig.put("providerId", slot)
        val prefs = activity.getSharedPreferences("dsh_runtime", Context.MODE_PRIVATE)
        val editor = prefs.edit()
            .putString("model_config", modelConfig.toString())
            .putLong(slotTimeKey(slot), System.currentTimeMillis())
        SecretStore.put(editor, slotKey(slot), provider.apiKey)
        SecretStore.put(editor, "model_api_key", provider.apiKey)
        if (!editor.commit()) return false
        runtime.writeModelConfig(modelConfig)
        return true
    }

    private fun pickSpecialProvider(
        providers: List<SpecialProvider>,
        preferredModel: String,
        defaultModel: String,
    ): Pair<SpecialProvider, String>? {
        val preferred = providers.firstOrNull { provider ->
            provider.apiKey.isNotEmpty() && provider.models.any { it.first == preferredModel }
        }
        if (preferred != null) return preferred to preferredModel
        val fallback = providers.firstOrNull { provider ->
            provider.apiKey.isNotEmpty() && provider.models.any { it.first == defaultModel }
        }
        if (fallback != null) return fallback to defaultModel
        for (provider in providers) {
            if (provider.apiKey.isNotEmpty() && provider.models.isNotEmpty()) {
                return provider to provider.models.first().first
            }
        }
        return null
    }

    /**
     * Copy credentials saved under the old slot algorithm into the unified
     * slot. The new slot wins when both exist; the legacy entry is removed in
     * the same commit so an upgrade never leaves a duplicate secret behind.
     */
    private fun migrateSlotKeys(
        prefs: android.content.SharedPreferences,
        config: JSONObject,
    ) {
        if (config.optString("baseURL").isBlank()) return
        val slot = providerSlot(config)
        val legacy = legacyProviderSlot(config)
        if (slot == legacy) return
        val legacyModel = SecretStore.get(prefs, slotKey(legacy)).takeIf { it.isNotBlank() }
        val legacySearch = SecretStore.get(prefs, slotSearchKey(legacy)).takeIf { it.isNotBlank() }
        if (legacyModel == null && legacySearch == null) return
        val editor = prefs.edit()
        if (SecretStore.get(prefs, slotKey(slot)).isBlank() && legacyModel != null) {
            SecretStore.put(editor, slotKey(slot), legacyModel)
            val updated = prefs.getLong(slotTimeKey(legacy), 0L)
            if (updated > 0) editor.putLong(slotTimeKey(slot), updated)
        }
        if (SecretStore.get(prefs, slotSearchKey(slot)).isBlank() && legacySearch != null) {
            SecretStore.put(editor, slotSearchKey(slot), legacySearch)
        }
        editor.remove(slotKey(legacy))
        editor.remove(slotSearchKey(legacy))
        editor.remove(slotTimeKey(legacy))
        editor.commit()
    }

    private fun migrateLegacyKeys(
        prefs: android.content.SharedPreferences,
        config: JSONObject,
    ) {
        if (config.optString("baseURL").isBlank()) return
        migrateSlotKeys(prefs, config)
        val slot = providerSlot(config)
        val editor = prefs.edit()
        if (SecretStore.get(prefs, slotKey(slot)).isBlank()) {
            SecretStore.get(prefs, "model_api_key")
                .takeIf { it.isNotBlank() }
                ?.let { SecretStore.put(editor, slotKey(slot), it) }
        }
        if (SecretStore.get(prefs, slotSearchKey(slot)).isBlank()) {
            SecretStore.get(prefs, "deepseek_search_api_key")
                .takeIf { it.isNotBlank() }
                ?.let { SecretStore.put(editor, slotSearchKey(slot), it) }
        }
        // Old DeepSeek configs implicitly reused the model key for web_search.
        if (config.optString("preset") == "deepseek" && !config.has("reuseModelKeyForSearch")) {
            config.put("reuseModelKeyForSearch", true)
        }
        editor.commit()
    }

    fun register(activity: Activity, messenger: BinaryMessenger) {
        val runtime = DshRuntimeHolder.get(activity)
        MethodChannel(messenger, NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(runtime.statusMap())
                "codeGraphInfo" -> runAsync(activity, result) { runtime.codeGraphInfo() }
                "setCodeGraphEnabled" -> runAsync(activity, result) {
                    runtime.setCodeGraphEnabled(call.argument<Boolean>("enabled") == true)
                    runtime.codeGraphInfo()
                }
                "deleteCodeGraphComponent" -> runAsync(activity, result) {
                    mapOf(
                        "deleted" to runtime.deleteCodeGraphComponent(),
                        "info" to runtime.codeGraphInfo(),
                    )
                }
                "install" -> runAsync(activity, result) {
                    runtime.installIfNeeded().toMap()
                }
                "start" -> {
                    DshRuntimeService.start(activity)
                    runAsync(activity, result) { runtime.start().toMap() }
                }
                "stop" -> {
                    DshRuntimeService.stop(activity)
                    runAsync(activity, result) { runtime.stop().toMap() }
                }
                "restart" -> runAsync(activity, result) {
                    runtime.stop()
                    DshRuntimeService.start(activity)
                    runtime.start().toMap()
                }
                "restartIfUnresponsive" -> {
                    // startLocalMode now goes through this handler even on a
                    // cold launch, so the foreground service must be up before
                    // any Host is spawned (otherwise Android can reclaim it).
                    DshRuntimeService.start(activity)
                    runAsync(activity, result) {
                        runtime.restartIfUnresponsive().toMap()
                    }
                }
                "readConnect" -> result.success(runtime.localConnect()?.toMap())
                "logs" -> runAsync(activity, result) {
                    runtime.tailLog(call.argument<Int>("lines") ?: 200)
                }
                "openUrl" -> {
                    val url = call.argument<String>("url")
                    if (url.isNullOrBlank()) {
                        result.error("URL", "URL is empty", null)
                    } else {
                        try {
                            activity.startActivity(
                                Intent(activity, DshWebActivity::class.java)
                                    .putExtra(DshWebActivity.EXTRA_URL, url),
                            )
                            result.success(null)
                        } catch (error: Throwable) {
                            result.error("URL", error.message ?: "cannot open URL", null)
                        }
                    }
                }
                "openPluginSurface" -> {
                    val url = call.argument<String>("url")
                    if (url.isNullOrBlank()) {
                        result.error("URL", "URL is empty", null)
                    } else {
                        try {
                            activity.startActivity(
                                Intent(activity, DshWebActivity::class.java)
                                    .putExtra(DshWebActivity.EXTRA_URL, url)
                                    .putExtra(
                                        DshWebActivity.EXTRA_TITLE,
                                        call.argument<String>("title") ?: "插件页面",
                                    )
                                    .putExtra(
                                        DshWebActivity.EXTRA_BADGE,
                                        call.argument<String>("badge") ?: "插件",
                                    ),
                            )
                            result.success(null)
                        } catch (error: Throwable) {
                            result.error("URL", error.message ?: "cannot open URL", null)
                        }
                    }
                }
                "openHtmlPreview" -> {
                    val root = call.argument<String>("root")
                    val path = call.argument<String>("path")
                    if (root.isNullOrBlank() || path.isNullOrBlank()) {
                        result.error("PATH", "workspace root and path are required", null)
                    } else {
                        try {
                            activity.startActivity(
                                Intent(activity, HtmlPreviewActivity::class.java)
                                    .putExtra(HtmlPreviewActivity.EXTRA_ROOT, root)
                                    .putExtra(HtmlPreviewActivity.EXTRA_PATH, path)
                                    .putExtra(
                                        HtmlPreviewActivity.EXTRA_TITLE,
                                        call.argument<String>("title") ?: "网页预览",
                                    ),
                            )
                            result.success(null)
                        } catch (error: Throwable) {
                            result.error("PREVIEW", error.message ?: "cannot open preview", null)
                        }
                    }
                }
                "openExternalUrl" -> {
                    val url = call.argument<String>("url")
                    val uri = try {
                        if (url.isNullOrBlank()) null else Uri.parse(url)
                    } catch (_: Throwable) {
                        null
                    }
                    val scheme = uri?.scheme?.lowercase()
                    if (uri == null || (scheme != "http" && scheme != "https")) {
                        result.error("URL", "only http(s) URLs are allowed", null)
                    } else {
                        try {
                            activity.startActivity(Intent(Intent.ACTION_VIEW, uri))
                            result.success(null)
                        } catch (error: Throwable) {
                            result.error("URL", error.message ?: "cannot open URL", null)
                        }
                    }
                }
                "getModelConfig" -> {
                    val prefs = activity.getSharedPreferences("dsh_runtime", Context.MODE_PRIVATE)
                    if (!SecretStore.migrate(prefs)) {
                        result.error("STORAGE", "模型凭据加密失败，已拒绝读取明文 Key", null)
                        return@setMethodCallHandler
                    }
                    val raw = prefs.getString("model_config", null)
                    val config = try {
                        if (raw.isNullOrBlank()) JSONObject() else JSONObject(raw)
                    } catch (error: Throwable) {
                        result.error("CONFIG", "模型配置损坏：${error.message ?: "JSON 解析失败"}", null)
                        return@setMethodCallHandler
                    }
                    if (config.optString("baseURL").isNotBlank()) {
                        migrateLegacyKeys(prefs, config)
                    }
                    val slot = providerSlot(config)
                    val slotModel = SecretStore.get(prefs, slotKey(slot)).trim()
                    val slotSearch = SecretStore.get(prefs, slotSearchKey(slot)).trim()
                    config.put("providerId", slot)
                    config.put("hasKey", slotModel.isNotEmpty())
                    config.put(
                        "hasSearchKey",
                        slotSearch.isNotEmpty() ||
                            (config.optBoolean("reuseModelKeyForSearch") && slotModel.isNotEmpty()),
                    )
                    config.put("keyTail", if (slotModel.length >= 4) slotModel.takeLast(4) else "")
                    config.put("keyUpdatedAt", prefs.getLong(slotTimeKey(slot), 0L))
                    result.success(config.toString())
                }
                "getModelKeyState" -> {
                    val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                    val config = JSONObject()
                        .put("preset", args["preset"]?.toString()?.trim().orEmpty())
                        .put("baseURL", normalizedBase(args["baseURL"]?.toString().orEmpty()))
                        .put("api", args["api"]?.toString()?.trim().orEmpty())
                    val prefs = activity.getSharedPreferences("dsh_runtime", Context.MODE_PRIVATE)
                    if (!SecretStore.migrate(prefs)) {
                        result.error("STORAGE", "模型凭据加密失败，已拒绝读取明文 Key", null)
                        return@setMethodCallHandler
                    }
                    migrateSlotKeys(prefs, config)
                    val active = prefs.getString("model_config", null)
                        ?.let { runCatching { JSONObject(it) }.getOrNull() }
                    if (active != null && providerSlot(active) == providerSlot(config)) {
                        migrateLegacyKeys(prefs, active)
                    }
                    val slot = providerSlot(config)
                    val slotModel = SecretStore.get(prefs, slotKey(slot)).trim()
                    val slotSearch = SecretStore.get(prefs, slotSearchKey(slot)).trim()
                    val reuse = args["reuseModelKeyForSearch"] == true
                    val effectiveSearch = slotSearch.ifEmpty { if (reuse) slotModel else "" }
                    val modelFingerprint =
                        prefs.getString(ModelEndpoints.ENV_MODEL_KEY_FP, "").orEmpty()
                    val searchFingerprint =
                        prefs.getString(ModelEndpoints.ENV_SEARCH_KEY_FP, "").orEmpty()
                    val activeModel = slotModel.isNotEmpty() &&
                        modelFingerprint == ModelEndpoints.fingerprint(slotModel)
                    val activeSearch = effectiveSearch.isNotEmpty() &&
                        searchFingerprint == ModelEndpoints.fingerprint(effectiveSearch)
                    result.success(
                        mapOf(
                            "hasKey" to slotModel.isNotEmpty(),
                            "hasSearchKey" to (
                                slotSearch.isNotEmpty() ||
                                    (reuse && slotModel.isNotEmpty())
                                ),
                            "keyTail" to if (slotModel.length >= 4) slotModel.takeLast(4) else "",
                            "keyUpdatedAt" to prefs.getLong(slotTimeKey(slot), 0L),
                            "active" to activeModel,
                            "activeSearch" to activeSearch,
                        ),
                    )
                }
                "markModelKeyActive" -> {
                    val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                    val config = JSONObject()
                        .put("preset", args["preset"]?.toString()?.trim().orEmpty())
                        .put("baseURL", normalizedBase(args["baseURL"]?.toString().orEmpty()))
                        .put("api", args["api"]?.toString()?.trim().orEmpty())
                    val prefs = activity.getSharedPreferences("dsh_runtime", Context.MODE_PRIVATE)
                    migrateSlotKeys(prefs, config)
                    val slot = providerSlot(config)
                    val modelKey = SecretStore.get(prefs, slotKey(slot))
                    val searchKey = SecretStore.get(prefs, slotSearchKey(slot))
                    val reuse = args["reuseModelKeyForSearch"] == true
                    val effectiveSearch = searchKey.ifEmpty { if (reuse) modelKey else "" }
                    val editor = prefs.edit()
                    if (modelKey.isNotEmpty()) {
                        editor.putString(
                            ModelEndpoints.ENV_MODEL_KEY_FP,
                            ModelEndpoints.fingerprint(modelKey),
                        )
                    } else {
                        editor.remove(ModelEndpoints.ENV_MODEL_KEY_FP)
                    }
                    if (effectiveSearch.isNotEmpty()) {
                        editor.putString(
                            ModelEndpoints.ENV_SEARCH_KEY_FP,
                            ModelEndpoints.fingerprint(effectiveSearch),
                        )
                    } else {
                        editor.remove(ModelEndpoints.ENV_SEARCH_KEY_FP)
                    }
                    if (!editor.commit()) {
                        result.error("STORAGE", "记录 Key 应用状态失败", null)
                        return@setMethodCallHandler
                    }
                    result.success(null)
                }
                "discoverModels" -> {
                    val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                    val base = normalizedBase(args["baseURL"]?.toString().orEmpty())
                    val api = args["api"]?.toString()?.trim().orEmpty()
                    val preset = args["preset"]?.toString()?.trim().orEmpty()
                    val config = JSONObject()
                        .put("preset", preset)
                        .put("baseURL", base)
                        .put("api", api)
                    val prefs = activity.getSharedPreferences("dsh_runtime", Context.MODE_PRIVATE)
                    if (!SecretStore.migrate(prefs)) {
                        result.error("STORAGE", "模型凭据加密失败，已拒绝读取明文 Key", null)
                        return@setMethodCallHandler
                    }
                    migrateSlotKeys(prefs, config)
                    val active = prefs.getString("model_config", null)
                        ?.let { runCatching { JSONObject(it) }.getOrNull() }
                    if (active != null && providerSlot(active) == providerSlot(config)) {
                        migrateLegacyKeys(prefs, active)
                    }
                    val slot = providerSlot(config)
                    val explicit = args["apiKey"]?.toString()?.trim().orEmpty()
                    val saved = SecretStore.get(prefs, slotKey(slot))
                    val key = explicit.ifEmpty { if (args["useSavedKey"] != false) saved else "" }
                    val host = runCatching { java.net.URI(base).host.orEmpty() }.getOrDefault("")
                    val noAuth = preset == "ollama" || ModelEndpoints.isLocalHost(host)
                    val showAll = args["showAll"] == true
                    Thread({
                        try {
                            val discovered = ModelDiscovery.discover(
                                baseURL = base,
                                api = api,
                                preset = preset,
                                apiKey = key,
                                showAll = showAll,
                                noAuth = noAuth,
                            ).toMutableMap()
                            discovered["keyTail"] = if (key.length >= 4) key.takeLast(4) else ""
                            activity.runOnUiThread { result.success(discovered) }
                        } catch (error: DiscoveryFailure) {
                            activity.runOnUiThread {
                                result.error(
                                    error.code,
                                    error.message,
                                    mapOf("statusCode" to error.statusCode, "snippet" to error.snippet),
                                )
                            }
                        } catch (error: Throwable) {
                            activity.runOnUiThread {
                                result.error("PROVIDER_ERROR", error.message ?: "模型列表请求失败", null)
                            }
                        }
                    }, "dsh-model-discovery").start()
                }
                "specialEditionInfo" -> {
                    val config = specialEditionAsset(activity)
                    result.success(if (config == null) mapOf("enabled" to false) else specialEditionInfo(config))
                }
                "applySpecialEdition" -> {
                    val config = specialEditionAsset(activity)
                    if (config == null) {
                        result.success(mapOf("enabled" to false))
                        return@setMethodCallHandler
                    }
                    val providers = specialEditionProviders(config)
                    if (providers.isEmpty()) {
                        result.error("SPECIAL_EDITION", "特别版内置模型列表缺失", null)
                        return@setMethodCallHandler
                    }
                    val prefs = activity.getSharedPreferences("dsh_runtime", Context.MODE_PRIVATE)
                    val existingConfig = try {
                        JSONObject(prefs.getString("model_config", "{}") ?: "{}")
                    } catch (_: Throwable) {
                        JSONObject()
                    }
                    val existingModel = existingConfig.optString("model").trim()
                    val preferred = pickSpecialProvider(
                        providers,
                        existingModel,
                        config.optString("defaultModel").trim(),
                    )
                    if (preferred == null) {
                        result.error("SPECIAL_EDITION", "特别版没有可用的内置 Key", null)
                        return@setMethodCallHandler
                    }
                    if (!applySpecialProvider(
                            activity,
                            runtime,
                            preferred.first,
                            preferred.second,
                            config.optBoolean("vision", true),
                        )
                    ) {
                        result.error("STORAGE", "特别版模型配置写入失败", null)
                        return@setMethodCallHandler
                    }
                    result.success(specialEditionInfo(config))
                }
                "applySpecialEditionModel" -> {
                    val model = call.argument<String>("model")?.trim().orEmpty()
                    if (model.isEmpty()) {
                        result.error("BAD_REQUEST", "缺少模型", null)
                        return@setMethodCallHandler
                    }
                    val config = specialEditionAsset(activity)
                    if (config == null) {
                        result.error("SPECIAL_EDITION", "特别版配置缺失", null)
                        return@setMethodCallHandler
                    }
                    val provider = specialEditionProviders(config)
                        .firstOrNull { item -> item.models.any { it.first == model } }
                    if (provider == null) {
                        result.error("SPECIAL_EDITION", "模型不在特别版允许列表中", null)
                        return@setMethodCallHandler
                    }
                    if (provider.apiKey.isEmpty()) {
                        result.error("SPECIAL_EDITION", "该模型的供应商 Key 缺失", null)
                        return@setMethodCallHandler
                    }
                    if (!applySpecialProvider(
                            activity,
                            runtime,
                            provider,
                            model,
                            config.optBoolean("vision", true),
                        )
                    ) {
                        result.error("STORAGE", "特别版模型配置写入失败", null)
                        return@setMethodCallHandler
                    }
                    result.success(specialEditionInfo(config))
                }
                "setModelConfig" -> {
                    val args = call.arguments as? Map<*, *> ?: emptyMap<Any, Any>()
                    val config = JSONObject()
                    for (key in listOf("preset", "name", "baseURL", "api", "model", "modelsSource")) {
                        config.put(
                            key,
                            if (key == "baseURL") normalizedBase(args[key]?.toString().orEmpty())
                            else args[key]?.toString()?.trim().orEmpty(),
                        )
                    }
                    (args["discoveredAt"] as? Number)?.toLong()?.let { config.put("discoveredAt", it) }
                    val models = JSONArray()
                    val seen = linkedSetOf<String>()
                    (args["models"] as? List<*>)?.forEach { value ->
                        val clean = value?.toString()?.trim().orEmpty()
                        if (clean.isNotEmpty() && seen.size < 500 && seen.add(clean)) {
                            models.put(clean)
                        }
                    }
                    config.put("models", models)
                    config.put("vision", args["vision"] != false)
                    val base = config.optString("baseURL")
                    val model = config.optString("model")
                    val name = config.optString("name")
                    val api = config.optString("api")
                    val key = args["apiKey"]?.toString()?.trim().orEmpty()
                    val searchKey = args["searchApiKey"]?.toString()?.trim().orEmpty()
                    when {
                        base.isEmpty() || model.isEmpty() -> {
                            result.error("BAD_REQUEST", "Base URL 和默认模型不能为空", null)
                            return@setMethodCallHandler
                        }
                        base.length > 2048 || model.length > 256 || name.length > 128 -> {
                            result.error("BAD_REQUEST", "模型配置字段过长", null)
                            return@setMethodCallHandler
                        }
                        api != "openai-completions" && api != "anthropic-messages" -> {
                            result.error("BAD_REQUEST", "不支持的模型接口协议", null)
                            return@setMethodCallHandler
                        }
                        key.length > 8192 || searchKey.length > 8192 -> {
                            result.error("BAD_REQUEST", "API Key 过长", null)
                            return@setMethodCallHandler
                        }
                    }
                    for (index in 0 until models.length()) {
                        if (models.optString(index).length > 256) {
                            result.error("BAD_REQUEST", "模型 ID 过长", null)
                            return@setMethodCallHandler
                        }
                    }
                    val prefs = activity.getSharedPreferences("dsh_runtime", Context.MODE_PRIVATE)
                    if (!SecretStore.migrate(prefs)) {
                        result.error("STORAGE", "模型凭据加密失败，已拒绝写入明文 Key", null)
                        return@setMethodCallHandler
                    }
                    val slot = providerSlot(config)
                    val existingModel = SecretStore.get(prefs, slotKey(slot))
                    val existingSearch = SecretStore.get(prefs, slotSearchKey(slot))
                    val useSavedKey = args["useSavedKey"] == true
                    val clearModelKey = args["clearModelKey"] == true
                    val useSavedSearchKey = args["useSavedSearchKey"] == true
                    val clearSearchKey = args["clearSearchKey"] == true
                    val reuseForSearch = args["reuseModelKeyForSearch"] == true
                    // llm-pi-ai rejects a route whose apiKeyEnv is unset. A
                    // loopback provider (including the bundled GGUF server)
                    // needs a credential for resolution even though the server
                    // ignores it; persist a dummy so it survives app restarts.
                    val localBase = base.startsWith("http://127.0.0.1") ||
                        base.startsWith("http://localhost") ||
                        base.startsWith("http://[::1]")
                    val effectiveModel = when {
                        clearModelKey && !localBase -> ""
                        key.isNotEmpty() -> key
                        useSavedKey && existingModel.isNotEmpty() -> existingModel
                        localBase -> "dsh-local"
                        else -> ""
                    }
                    val effectiveSearch = when {
                        clearSearchKey -> ""
                        searchKey.isNotEmpty() -> searchKey
                        useSavedSearchKey -> existingSearch
                        reuseForSearch -> effectiveModel
                        else -> ""
                    }
                    config.put("providerId", slot)
                    config.put("reuseModelKeyForSearch", reuseForSearch)
                    val editor = prefs.edit().putString("model_config", config.toString())
                    if (key.isNotEmpty()) {
                        SecretStore.put(editor, slotKey(slot), key)
                        editor.putLong(slotTimeKey(slot), System.currentTimeMillis())
                    }
                    if (clearModelKey) {
                        editor.remove(slotKey(slot))
                        editor.remove(slotTimeKey(slot))
                    }
                    if (searchKey.isNotEmpty()) SecretStore.put(editor, slotSearchKey(slot), searchKey)
                    if (clearSearchKey) editor.remove(slotSearchKey(slot))
                    SecretStore.put(editor, "model_api_key", effectiveModel)
                    SecretStore.put(editor, "deepseek_search_api_key", effectiveSearch)
                    if (!editor.commit()) {
                        result.error("STORAGE", "模型配置写入失败", null)
                        return@setMethodCallHandler
                    }
                    // Preferences are the source of truth; the next Host start
                    // rewrites the patch from them. A failed patch write here is
                    // therefore recoverable and must not make the caller think
                    // the whole save was rejected.
                    runCatching { runtime.writeModelConfig(config) }
                        .onFailure { Log.w("RuntimeChannel", "model patch write failed", it) }
                    result.success(config.toString())
                }
                "clearModelConfig" -> {
                    val clearKeys = call.argument<Boolean>("clearKeys") ?: true
                    val prefs = activity.getSharedPreferences("dsh_runtime", Context.MODE_PRIVATE)
                    val editor = prefs.edit()
                        .remove("model_config")
                        .remove("model_api_key")
                        .remove("deepseek_search_api_key")
                        .remove(ModelEndpoints.ENV_MODEL_KEY_FP)
                        .remove(ModelEndpoints.ENV_SEARCH_KEY_FP)
                    if (clearKeys) {
                        for (key in prefs.all.keys.toList()) {
                            if (key.startsWith("model_key_") || key.startsWith("search_key_")) {
                                editor.remove(key)
                            }
                        }
                    }
                    if (!editor.commit()) {
                        result.error("STORAGE", "模型配置清除失败", null)
                        return@setMethodCallHandler
                    }
                    runCatching { runtime.clearModelConfig() }
                        .onFailure { Log.w("RuntimeChannel", "model patch clear failed", it) }
                    result.success(null)
                }
                "clearUnusedModelKeys" -> {
                    val prefs = activity.getSharedPreferences("dsh_runtime", Context.MODE_PRIVATE)
                    val active = prefs.getString("model_config", null)
                        ?.let { runCatching { JSONObject(it) }.getOrNull() }
                    if (active == null) {
                        result.error("NO_ACTIVE_CONFIG", "当前没有生效的模型配置", null)
                        return@setMethodCallHandler
                    }
                    val activeSlot = providerSlot(active)
                    val editor = prefs.edit()
                    var removed = 0
                    for (key in prefs.all.keys.toList()) {
                        val slot = when {
                            key.startsWith("model_key_time_") -> key.removePrefix("model_key_time_")
                            key.startsWith("model_key_") -> key.removePrefix("model_key_")
                            key.startsWith("search_key_") -> key.removePrefix("search_key_")
                            else -> null
                        } ?: continue
                        if (slot == activeSlot) continue
                        editor.remove(key)
                        removed += 1
                    }
                    if (!editor.commit()) {
                        result.error("STORAGE", "清理旧 Key 失败", null)
                        return@setMethodCallHandler
                    }
                    result.success(mapOf("removed" to removed, "activeSlot" to activeSlot))
                }
                "openVendorBatterySettings" -> {
                    val candidates = listOf(
                        ComponentName(
                            "com.vivo.permissionmanager",
                            "com.vivo.permissionmanager.activity.BatteryManagementActivity",
                        ),
                        ComponentName(
                            "com.vivo.permissionmanager",
                            "com.vivo.permissionmanager.activity.BatteryOptimizeActivity",
                        ),
                        ComponentName(
                            "com.iqoo.secure",
                            "com.iqoo.secure.ui.phoneoptimize.BatteryOptimizeActivity",
                        ),
                        ComponentName(
                            "com.iqoo.secure",
                            "com.iqoo.secure.ui.phoneoptimize.BatteryManagementActivity",
                        ),
                        ComponentName(
                            "com.vivo.abe",
                            "com.vivo.abe.ui.activity.BatteryManagementActivity",
                        ),
                    )
                    val intents = candidates.map { component ->
                        Intent().setComponent(component).apply {
                            putExtra("packageName", activity.packageName)
                            putExtra("pkgName", activity.packageName)
                            putExtra("packagename", activity.packageName)
                        }
                    } + listOf(
                        Intent("com.vivo.permissionmanager.action.BATTERY_MANAGEMENT").apply {
                            putExtra("packageName", activity.packageName)
                            putExtra("pkgName", activity.packageName)
                        },
                    )
                    var opened = "unavailable"
                    for (intent in intents) {
                        if (intent.resolveActivity(activity.packageManager) == null) continue
                        try {
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            activity.startActivity(intent)
                            opened = "vivo"
                            break
                        } catch (_: Throwable) {
                            // try the next OEM entry
                        }
                    }
                    if (opened == "unavailable") {
                        try {
                            activity.startActivity(
                                Intent(
                                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                    Uri.parse("package:${activity.packageName}"),
                                ),
                            )
                            opened = "app"
                        } catch (_: Throwable) {
                            opened = "unavailable"
                        }
                    }
                    result.success(opened)
                }
                "openVendorAutostartSettings" -> {
                    val candidates = listOf(
                        Intent().setComponent(
                            ComponentName(
                                "com.vivo.permissionmanager",
                                "com.vivo.permissionmanager.activity.BgStartUpManagerActivity",
                            ),
                        ),
                        Intent().setComponent(
                            ComponentName(
                                "com.iqoo.secure",
                                "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager",
                            ),
                        ),
                        Intent("com.vivo.permissionmanager.action.BgStartUpManager"),
                    )
                    var opened = "unavailable"
                    for (intent in candidates) {
                        if (intent.resolveActivity(activity.packageManager) == null) continue
                        try {
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            activity.startActivity(intent)
                            opened = "vivo"
                            break
                        } catch (_: Throwable) {
                            // try the next OEM entry
                        }
                    }
                    if (opened == "unavailable") {
                        try {
                            activity.startActivity(
                                Intent(
                                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                    Uri.parse("package:${activity.packageName}"),
                                ),
                            )
                            opened = "app"
                        } catch (_: Throwable) {
                            opened = "unavailable"
                        }
                    }
                    result.success(opened)
                }
                "requestBatteryExemption" -> {
                    val power = activity.getSystemService(Context.POWER_SERVICE) as PowerManager
                    if (power.isIgnoringBatteryOptimizations(activity.packageName)) {
                        result.success("already")
                    } else {
                        val packageUri = Uri.parse("package:${activity.packageName}")
                        try {
                            activity.startActivity(
                                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, packageUri),
                            )
                            result.success("requested")
                        } catch (_: Throwable) {
                            try {
                                activity.startActivity(
                                    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri),
                                )
                                result.success("app_details")
                            } catch (error: Throwable) {
                                result.error("BATTERY", error.message ?: "cannot open settings", null)
                            }
                        }
                    }
                }
                "workspaceInfo" -> {
                    val defaultDir = File(
                        activity.getExternalFilesDir(null) ?: activity.filesDir,
                        "workspace",
                    ).apply { mkdirs() }
                    val sharedRoot = Environment.getExternalStorageDirectory()?.absolutePath
                    val hasAllFiles = Build.VERSION.SDK_INT < Build.VERSION_CODES.R ||
                        Environment.isExternalStorageManager()
                    result.success(
                        mapOf(
                            "defaultRoot" to defaultDir.absolutePath,
                            "sharedRoot" to sharedRoot,
                            "hasAllFilesAccess" to hasAllFiles,
                            "volumes" to StorageVolumes.enumerate(activity, defaultDir.absolutePath),
                        ),
                    )
                }
                "requestAllFilesAccess" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
                        result.success("unsupported")
                    } else if (Environment.isExternalStorageManager()) {
                        result.success("already")
                    } else {
                        try {
                            activity.startActivity(
                                Intent(
                                    Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                                    Uri.parse("package:${activity.packageName}"),
                                ),
                            )
                            result.success("requested")
                        } catch (_: Throwable) {
                            try {
                                activity.startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
                                result.success("requested")
                            } catch (error: Throwable) {
                                result.error("STORAGE", error.message ?: "cannot open settings", null)
                            }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun runAsync(activity: Activity, result: MethodChannel.Result, block: () -> Any?) {
        Thread({
            val outcome = runCatching(block)
            activity.runOnUiThread {
                outcome
                    .onSuccess { result.success(it) }
                    .onFailure { result.error("RUNTIME", it.message ?: "runtime error", null) }
            }
        }, "dsh-runtime-channel").start()
    }
}
