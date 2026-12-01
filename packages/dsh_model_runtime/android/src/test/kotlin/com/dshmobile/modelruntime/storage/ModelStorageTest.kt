package com.dshmobile.modelruntime.storage

import com.dshmobile.modelruntime.catalog.CatalogFile
import com.dshmobile.modelruntime.catalog.CatalogLicense
import com.dshmobile.modelruntime.catalog.CatalogModel
import com.dshmobile.modelruntime.catalog.CatalogSharedFile
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File

class ModelStorageTest {
    private lateinit var root: File
    private lateinit var storage: ModelStorage
    private lateinit var model: CatalogModel
    private lateinit var shared: CatalogSharedFile

    @Before
    fun setUp() {
        root = File.createTempFile("dmr-storage", "").let {
            it.delete()
            it.mkdirs()
            it
        }
        storage = ModelStorage(root, File(root, "downloads"))
        shared = CatalogSharedFile(
            id = "enc",
            name = "Encoder",
            file = CatalogFile(
                name = "split_files/vae/enc.bin",
                size = 4,
                sha256 = "a".repeat(64),
                url = "https://example.invalid/enc.bin",
                mirrors = emptyList(),
            ),
            note = "shared",
        )
        model = CatalogModel(
            id = "img",
            name = "Image",
            family = "image",
            engine = "sd.cpp",
            format = "gguf",
            quantization = "Q4",
            tier = "C",
            description = "",
            version = "1.0.0",
            minRamMb = 1024,
            recommendedRamMb = 2048,
            license = CatalogLicense(
                name = "Apache-2.0",
                url = null,
                commercialUse = true,
                version = "1",
                notice = null,
            ),
            files = listOf(
                CatalogFile(
                    name = "body.gguf",
                    size = 4,
                    sha256 = "b".repeat(64),
                    url = "https://example.invalid/body.gguf",
                    mirrors = emptyList(),
                ),
            ),
            debugOnly = false,
            sharedFiles = listOf(shared),
        )
    }

    @After
    fun tearDown() {
        root.deleteRecursively()
    }

    @Test
    fun `installs shared file once and counts missing bytes`() {
        assertEquals(4, storage.missingSharedBytes(model))
        val source = File(root, "enc-source.bin").apply {
            writeBytes(byteArrayOf(1, 2, 3, 4))
        }
        storage.installSharedFile(shared, source)
        assertTrue(storage.isSharedInstalled(shared))
        assertEquals(0, storage.missingSharedBytes(model))
        assertEquals(
            4,
            storage.sharedFilePath("enc", "split_files/vae/enc.bin").length(),
        )
    }

    @Test
    fun `model install requires own and shared files`() {
        val bodySource = File(root, "body-source.bin").apply {
            writeBytes(byteArrayOf(5, 6, 7, 8))
        }
        storage.installFile(model.id, bodySource, "body.gguf")
        storage.writeInstall(
            InstallRecord(
                modelId = model.id,
                version = model.version,
                files = listOf(InstalledFile("body.gguf", 4, "b".repeat(64))),
                installedAt = 1,
                verifiedAt = 1,
                licenseVersion = "1",
                sharedFiles = listOf(InstalledSharedFile("enc", shared.file.name, 4, "a".repeat(64))),
            ),
        )
        assertFalse(storage.isInstalled(model))
        val encSource = File(root, "enc-source.bin").apply {
            writeBytes(byteArrayOf(1, 2, 3, 4))
        }
        storage.installSharedFile(shared, encSource)
        assertTrue(storage.isInstalled(model))
    }

    @Test
    fun `shared path cannot escape directory`() {
        assertThrows(IllegalArgumentException::class.java) {
            storage.sharedFilePath("enc", "../escape.bin")
        }
    }

    @Test
    fun `deleting a model keeps shared files`() {
        storage.installSharedFile(
            shared,
            File(root, "enc-source.bin").apply { writeBytes(byteArrayOf(1, 2, 3, 4)) },
        )
        storage.deleteModel(model.id)
        assertTrue(storage.isSharedInstalled(shared))
        storage.deleteShared("enc")
        assertFalse(storage.isSharedInstalled(shared))
    }
}
