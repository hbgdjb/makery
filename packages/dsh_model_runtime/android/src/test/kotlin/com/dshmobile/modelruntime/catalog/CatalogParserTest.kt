package com.dshmobile.modelruntime.catalog

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class CatalogParserTest {

    @Test
    fun `debug catalog exposes demo entry and release filters it`() {
        val raw = catalogJson(debugOnly = true)
        val debug = CatalogParser.parse(raw, isDebuggable = true)
        assertEquals(2, debug.models.size)
        assertTrue(debug.models.any { it.id == "demo" })

        val release = CatalogParser.parse(raw, isDebuggable = false)
        assertEquals(1, release.models.size)
        assertFalse(release.models.any { it.id == "demo" })
    }

    @Test
    fun `unverified file is marked and still downloadable`() {
        val model = CatalogParser.parse(catalogJson(debugOnly = false), false)
            .models.first { it.id == "demo-llm" }
        assertTrue(model.unverified)
        assertTrue(model.downloadable)
        assertEquals(1024L, model.totalBytes)
    }

    @Test
    fun `release rejects http catalog entries`() {
        val raw = catalogJson(debugOnly = false).replace("https://", "http://")
        assertThrows(CatalogException::class.java) {
            CatalogParser.parse(raw, isDebuggable = false)
        }
    }

    @Test
    fun `invalid id and sha are rejected`() {
        assertThrows(CatalogException::class.java) {
            CatalogParser.parse(catalogJson(debugOnly = false).replace("\"demo-llm\"", "\"../x\""), true)
        }
        assertThrows(CatalogException::class.java) {
            CatalogParser.parse(
                catalogJson(debugOnly = false).replace("\"sha256\": null", "\"sha256\": \"xyz\""),
                true,
            )
        }
    }

    @Test
    fun `disabled entry is kept visible but not downloadable`() {
        val raw = catalogJson(debugOnly = false).replace(
            "\"id\": \"demo-llm\"",
            "\"id\": \"demo-llm\", \"disabled\": true, \"disabledReason\": \"missing encoder\"",
        )
        val model = CatalogParser.parse(raw, false).models.first { it.id == "demo-llm" }
        assertTrue(model.disabled)
        assertFalse(model.downloadable)
        assertEquals("missing encoder", model.pendingReason)
    }

    @Test
    fun `duplicate ids are rejected`() {
        val raw = """
            {"schemaVersion":1,"models":[
              {"id":"a","name":"A","family":"llm","files":[]},
              {"id":"a","name":"B","family":"llm","files":[]}
            ]}
        """.trimIndent()
        assertThrows(CatalogException::class.java) {
            CatalogParser.parse(raw, true)
        }
    }

    @Test
    fun `shared files are resolved and counted`() {
        val sharedJson = """
            "sharedFiles": [
              {
                "id": "enc",
                "name": "Shared encoder",
                "fileName": "split/enc.gguf",
                "size": 100,
                "sha256": "${"a".repeat(64)}",
                "url": "https://example.invalid/enc.gguf"
              }
            ],
        """.trimIndent()
        val raw = catalogJson(debugOnly = false)
            .replace("\"models\": [", "$sharedJson\n  \"models\": [")
            .replace(
                "\"id\": \"demo-llm\"",
                "\"id\": \"demo-llm\", \"sharedFiles\": [\"enc\"]",
            )
        val model = CatalogParser.parse(raw, false).models.first { it.id == "demo-llm" }
        assertEquals(1, model.sharedFiles.size)
        assertEquals("split/enc.gguf", model.sharedFiles.single().file.name)
        assertEquals(1124L, model.totalBytes)
        assertTrue(model.downloadable)
    }

    @Test
    fun `unknown shared file is rejected`() {
        val raw = catalogJson(debugOnly = false).replace(
            "\"id\": \"demo-llm\"",
            "\"id\": \"demo-llm\", \"sharedFiles\": [\"missing\"]",
        )
        assertThrows(CatalogException::class.java) {
            CatalogParser.parse(raw, false)
        }
    }

    @Test
    fun `bundled catalog parses`() {
        val candidates = listOf(
            File("src/main/assets/model_catalog.json"),
            File("android/src/main/assets/model_catalog.json"),
        )
        val file = candidates.firstOrNull { it.isFile } ?: return
        val raw = file.readText()
        val debug = CatalogParser.parse(raw, isDebuggable = true)
        assertTrue(debug.models.size >= 6)
        assertTrue(debug.models.any { it.id == "qwen3.5-2b-q4km" })
        assertTrue(debug.models.any { it.id == "demo-tiny-llm" })
        assertEquals(2, debug.sharedFiles.size)
        val flux = debug.models.first { it.id == "flux2-klein-4b-q4" }
        assertEquals(2, flux.sharedFiles.size)
        assertTrue(flux.downloadable)
        val kokoro = debug.models.first { it.id == "kokoro-82m" }
        assertTrue(kokoro.files.any { it.name.startsWith("dict/") })
        val rapid = debug.models.first { it.id == "rapidocr" }
        assertTrue(rapid.files.any { it.name.contains("cls") })
        val release = CatalogParser.parse(raw, isDebuggable = false)
        assertFalse(release.models.any { it.id == "demo-tiny-llm" })
    }

    private fun catalogJson(debugOnly: Boolean): String = """
        {
          "schemaVersion": 1,
          "models": [
            {
              "id": "demo-llm",
              "name": "Demo",
              "family": "llm",
              "engine": "llama.cpp",
              "format": "gguf",
              "quantization": "Q4_0",
              "tier": "A",
              "version": "1.0.0",
              "minRamMb": 512,
              "recommendedRamMb": 1024,
              "license": {"name": "Apache-2.0", "commercialUse": true, "version": "1"},
              "files": [
                {
                  "name": "demo.gguf",
                  "size": 1024,
                  "sha256": null,
                  "url": "https://example.invalid/demo.gguf",
                  "mirrors": []
                }
              ]
            },
            {
              "id": "demo",
              "name": "Debug Demo",
              "family": "llm",
              "engine": "llama.cpp",
              "format": "gguf",
              "quantization": "Q4_0",
              "tier": "A",
              "version": "1.0.0",
              "minRamMb": 512,
              "recommendedRamMb": 1024,
              "license": {"name": "Apache-2.0", "commercialUse": true, "version": "1"},
              "files": [],
              "debugOnly": $debugOnly
            }
          ]
        }
    """.trimIndent()
}
