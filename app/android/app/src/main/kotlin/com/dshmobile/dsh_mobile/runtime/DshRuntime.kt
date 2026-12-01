package com.dshmobile.dsh_mobile.runtime

import android.content.Context
import android.os.Build
import android.util.Base64
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.io.RandomAccessFile
import java.net.InetSocketAddress
import java.net.Socket
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.cert.X509Certificate
import java.util.TimeZone
import java.util.zip.ZipInputStream
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.X509TrustManager

/**
 * Owns the bundled DSH runtime inside app-private storage.
 *
 * Android only allows executing ELF files from the native library directory,
 * so Node and every executable helper (bash/git/rg/python) live in jniLibs.
 * Everything else is extracted from assets into filesDir; native modules
 * (node-pty) are dlopen'ed from there.
 */
class DshRuntime(private val context: Context) {

    enum class State { IDLE, INSTALLING, STARTING, RUNNING, ERROR }

    data class Status(
        val state: State,
        val message: String? = null,
        val port: Int = 0,
        val version: String? = null,
        val pid: Int = 0,
        /** True when this app process did not spawn the host but took it over. */
        val adopted: Boolean = false,
        val bootId: String? = null,
    ) {
        fun toMap(): Map<String, Any?> = mapOf(
            "state" to state.name.lowercase(),
            "message" to message,
            "port" to port,
            "version" to version,
            "pid" to pid,
            "adopted" to adopted,
            "bootId" to bootId,
        )
    }

    data class LocalConnect(
        val host: String,
        val port: Int,
        val path: String,
        val fingerprint: String,
        val code: String,
        val expiresAt: Long,
        val webUrl: String? = null,
        val version: Int = 1,
        val pid: Int = 0,
        val bootId: String? = null,
        val hostToken: String? = null,
        val ready: Boolean = false,
    ) {
        fun toMap(): Map<String, Any?> = mapOf(
            "host" to host,
            "port" to port,
            "path" to path,
            "fingerprint" to fingerprint,
            "code" to code,
            "expiresAt" to expiresAt,
            "webUrl" to webUrl,
            "version" to version,
            "pid" to pid,
            "bootId" to bootId,
            "ready" to ready,
        )
    }

    val root = File(context.filesDir, "dsh")
    private val runtimeDir = File(root, "runtime")
    private val dshDir = File(runtimeDir, "dsh")
    private val homeDir = File(runtimeDir, "home")
    private val libDir = File(root, "lib")
    private val binDir = File(root, "bin")
    private val gitDir = File(root, "git")
    private val pyDir = File(root, "py")
    private val tmpDir = File(root, "tmp")
    private val marker = File(root, ".installed")
    private val logFile = File(root, "host.log")
    private val modelConfigFile = File(root, "model-config.yml")
    private val codegraphDir = File(root, "codegraph")
    private val codegraphHome = File(root, "codegraph-home")
    private val codegraphConfigFile = File(root, "codegraph-mcp.yml")
    private val codegraphMarker = File(codegraphDir, ".installed")
    /** Extracted component size; a 135 MB tree walk must not run per settings tap. */
    @Volatile
    private var codegraphBytesCache: Long? = null
    private val lock = Any()

    private var process: Process? = null
    /** Drain thread from the last stop(); start() joins it before spawning. */
    private var stopJob: Thread? = null

    /** A host started by a previous app process that we chose to take over. */
    private var adoptedPid: Int = 0
    private var adoptedBootId: String? = null
    private var lastStartupError: String? = null

    @Volatile
    var status: Status = Status(State.IDLE)
        private set

    val isInstalled: Boolean
        get() = marker.exists() && File(dshDir, HOST_ENTRY).exists()

    private val nodePath: String
        get() = File(context.applicationInfo.nativeLibraryDir, "libnode.so").absolutePath

    private val bashPath: String
        get() = File(context.applicationInfo.nativeLibraryDir, "libbash.so").absolutePath

    private val gitPath: String
        get() = File(context.applicationInfo.nativeLibraryDir, "libgit.so").absolutePath

    private val rgPath: String
        get() = File(context.applicationInfo.nativeLibraryDir, "librg.so").absolutePath

    private val pythonLauncher: String
        get() = File(context.applicationInfo.nativeLibraryDir, "libpython.so").absolutePath

    private val pnpmLauncher: String
        get() = File(context.applicationInfo.nativeLibraryDir, "libpnpm.so").absolutePath

    /** Install the runtime if needed and repair executable helpers. */
    fun installIfNeeded(onProgress: (String) -> Unit = {}): Status = synchronized(lock) {
        if (process?.isAlive == true) return status
        val installed = runCatching { marker.readText().trim() }.getOrDefault("")
        if (installed == RUNTIME_VERSION && isInstalled) {
            onProgress("修复运行环境")
            prepareDirectories()
            homeDir.mkdirs()
            linkAll()
            writeSupportFiles()
            installCodeGraphIfNeeded()
            status = status.copy(state = State.IDLE, message = "运行时已安装")
            return status
        }

        status = Status(State.INSTALLING, "准备目录")
        onProgress("准备目录")
        prepareDirectories()

        // An orphan host from the previous app process can still be serving
        // 9450 from the runtime directory we are about to replace. Kill it now;
        // otherwise the next start() legally adopts the OLD host and the new
        // runtime/gateway never runs.
        runCatching { cleanupStaleHosts() }.onFailure {
            Log.w(TAG, "cleanup before runtime upgrade failed", it)
        }

        val stage = File(root, "runtime-stage")
        if (stage.exists() && !stage.deleteRecursively()) {
            status = Status(State.ERROR, "无法清理旧的运行时临时目录")
            return status
        }
        onProgress("解压 Agent 运行时")
        status = Status(State.INSTALLING, "解压 Agent 运行时")
        unzipAsset("dsh-runtime.zip", stage)

        val stagedDsh = File(stage, "dsh")
        if (!stagedDsh.isDirectory) {
            status = Status(State.ERROR, "运行时资产缺少 dsh 目录")
            return status
        }
        if (dshDir.exists() && !dshDir.deleteRecursively()) {
            status = Status(State.ERROR, "无法替换旧的 Agent 运行时")
            return status
        }
        if (!stagedDsh.renameTo(dshDir)) {
            copyDirectory(stagedDsh, dshDir)
            stagedDsh.deleteRecursively()
        }

        // Preserve user sessions/credentials across upgrades; seed the profile
        // only when the home directory has no profile yet.
        val stagedHome = File(stage, "home")
        if (stagedHome.isDirectory) {
            if (!homeDir.exists()) {
                if (!stagedHome.renameTo(homeDir)) {
                    copyDirectory(stagedHome, homeDir)
                }
            } else if (!File(homeDir, ".dsh/profiles").exists()) {
                copyDirectory(stagedHome, homeDir)
            } else {
                // Existing install: keep sessions/credentials/cordis config but
                // refresh the profile's package metadata and vendored pnpm files.
                mergeProfileSupport(stage)
            }
            stagedHome.deleteRecursively()
        }
        homeDir.mkdirs()
        File(homeDir, ".dsh/logs").mkdirs()

        // pnpm lives beside dsh/ and home/; the wrapper finds it through HOME.
        val stagedPnpm = File(stage, "pnpm")
        if (stagedPnpm.isDirectory) {
            val pnpmDir = File(runtimeDir, "pnpm")
            if (pnpmDir.exists()) pnpmDir.deleteRecursively()
            if (!stagedPnpm.renameTo(pnpmDir)) {
                copyDirectory(stagedPnpm, pnpmDir)
            }
        }
        val stagedPnpmHome = File(stage, "pnpm-home")
        if (stagedPnpmHome.isDirectory) {
            val pnpmHome = File(runtimeDir, "pnpm-home")
            if (pnpmHome.exists()) pnpmHome.deleteRecursively()
            if (!stagedPnpmHome.renameTo(pnpmHome)) {
                copyDirectory(stagedPnpmHome, pnpmHome)
            }
        }
        stage.deleteRecursively()

        onProgress("解压依赖库")
        status = Status(State.INSTALLING, "解压依赖库")
        val abi = resolveAbiAssetDir()
        // These directories are generated from assets; clear them so dangling
        // symlinks from a previous nativeLibraryDir cannot break extraction.
        for (dir in listOf(libDir, gitDir, pyDir)) {
            if (dir.exists()) dir.deleteRecursively()
            dir.mkdirs()
        }
        unzipAsset("abi/$abi/libs.zip", libDir)
        unzipAsset("abi/$abi/git.zip", gitDir)
        unzipAsset("abi/$abi/python.zip", pyDir)
        copyAsset("cacert.pem", File(root, "cacert.pem"))

        onProgress("准备插件依赖")
        status = Status(State.INSTALLING, "准备插件依赖")
        provisionPlugins()

        onProgress("配置可执行文件")
        linkAll()
        writeSupportFiles()
        installCodeGraphIfNeeded()
        marker.writeText(RUNTIME_VERSION)
        status = Status(State.IDLE, "运行时已安装")
        status
    }

    /**
     * Start the DSH Host.
     *
     * Android may kill the app process while its Node child survives as an
     * orphan holding 3080/9450 and the session write lock. A new host would
     * then die on EADDRINUSE while "port is open" still looked healthy. Startup
     * therefore proves ownership in this order:
     *
     *  1. adopt a ready host left behind by the previous app process;
     *  2. otherwise terminate leftover hosts by pid (a `Process` handle from a
     *     previous process cannot reach them);
     *  3. spawn and wait for a v2 local-connect.json carrying this spawn's
     *     one-time host token plus ready=true.
     */
    fun start(): Status = synchronized(lock) {
        if (status.state == State.RUNNING && isPortOpen(GATEWAY_PORT) &&
            (process?.isAlive == true || (adoptedPid > 0 && isProcessAlive(adoptedPid))) &&
            !isProcessStopped(currentPid(process) ?: adoptedPid)
        ) {
            return status
        }
        if (status.state == State.RUNNING &&
            isProcessStopped(currentPid(process) ?: adoptedPid)
        ) {
            // A frozen (SIGSTOP) host still owns the port and the session write
            // locks, but it cannot serve. Treat it as dead so cleanup replaces
            // it instead of reporting a healthy RUNNING state forever.
            Log.w(TAG, "host pid=${currentPid(process) ?: adoptedPid} is stopped; restarting")
            status = Status(State.IDLE, "本机 Agent 已暂停，正在重启")
        }
        stopJob?.let { job ->
            if (job.isAlive) {
                Log.i(TAG, "waiting for the previous host to finish stopping")
                job.join(12_000)
            }
            if (!job.isAlive) stopJob = null
        }
        if (process?.isAlive == true &&
            (status.state != State.RUNNING || !isPortOpen(GATEWAY_PORT))
        ) {
            // Alive but not serving (or a failed earlier start): a Process
            // handle alone is not proof of a usable host.
            runCatching { process?.destroyForcibly() }
            process = null
        }
        val installed = installIfNeeded()
        if (installed.state == State.ERROR) return installed
        refreshModelConfigOverlay()
        refreshCodeGraphOverlay()

        val entry = File(dshDir, HOST_ENTRY)
        val node = File(nodePath)
        if (!entry.exists()) return Status(State.ERROR, "内核入口缺失").also { status = it }
        if (!node.exists()) return Status(State.ERROR, "Node 运行时缺失：${node.absolutePath}").also { status = it }

        adoptedHost()?.let { host ->
            status = Status(
                State.RUNNING,
                "已接管本机 Agent（pid ${host.pid}）",
                GATEWAY_PORT,
                dshVersion(),
                host.pid,
                true,
                host.bootId,
            )
            Log.i(TAG, "adopted host pid=${host.pid} bootId=${host.bootId}")
            return status
        }
        cleanupStaleHosts()

        status = Status(State.STARTING, "启动本机 Agent")
        lastStartupError = null
        val hostToken = java.util.UUID.randomUUID().toString()
        val command = buildList {
            // Android kills the app's whole process group when the task/app
            // process dies. `setsid` gives the Host its own session so a
            // background turn keeps running and the next app process can
            // adopt it instead of finding dead ports and a stale lock.
            val setsid = File("/system/bin/setsid")
            if (setsid.canExecute()) add(setsid.absolutePath)
            addAll(listOf(
                nodePath,
                "--expose-internals",
                entry.absolutePath,
                "--profile",
                "local",
            ))
            if (modelConfigFile.exists()) {
                add("--patch")
                add(modelConfigFile.absolutePath)
            }
            if (codegraphConfigFile.exists()) {
                add("--patch")
                add(codegraphConfigFile.absolutePath)
            }
            addAll(listOf("--no-open", "--port", WEB_PORT.toString()))
        }
        val builder = ProcessBuilder(command)
            .directory(dshDir)
            .redirectErrorStream(true)
        builder.environment().putAll(buildEnvironment())
        // The gateway refuses to start twice per data directory and exits with
        // distinct codes instead of lingering half-alive.
        builder.environment()["DSH_MOBILE_RUNTIME"] = "1"
        builder.environment()["DSH_MOBILE_HOST_TOKEN"] = hostToken
        var retriedAfterAlreadyRunning = false
        while (true) {
            try {
                val started = builder.start()
                process = started
                copyLogs(started)
                val ready = waitForOwnHost(started, hostToken, 120_000)
                if (ready) {
                    val info = localConnect(quiet = true)
                    Log.i(TAG, "local-connect pid=${info?.pid} bootId=${info?.bootId} token-ok")
                    status = Status(
                        State.RUNNING,
                        "本机 Agent 已就绪",
                        GATEWAY_PORT,
                        dshVersion(),
                        info?.pid ?: 0,
                        false,
                        info?.bootId,
                    )
                    return status
                }
                val exitCode = runCatching { started.exitValue() }.getOrDefault(-1)
                if (exitCode == 75 && !retriedAfterAlreadyRunning) {
                    // Gateway says HOST_ALREADY_RUNNING: another detached host
                    // holds host.lock (possibly still starting) or a stale lock
                    // points at a non-host pid. Adopt it if it became ready,
                    // otherwise clear orphans/lock and retry once.
                    retriedAfterAlreadyRunning = true
                    Log.w(TAG, "host exited 75 (already running); adopting or cleaning up")
                    status = Status(State.STARTING, "检测到已有本机 Agent，正在接管")
                    waitForAdoptableHost(5_000)?.let { host ->
                        lastStartupError = null
                        status = Status(
                            State.RUNNING,
                            "已接管本机 Agent（pid ${host.pid}）",
                            GATEWAY_PORT,
                            dshVersion(),
                            host.pid,
                            true,
                            host.bootId,
                        )
                        Log.i(TAG, "adopted host after exit 75 pid=${host.pid}")
                        return status
                    }
                    cleanupStaleHosts()
                    clearNonHostHostLock()
                    if (process === started) process = null
                    lastStartupError = null
                    status = Status(State.STARTING, "清理旧 Host 后重启本机 Agent")
                    continue
                }
                if (started.isAlive) runCatching { started.destroyForcibly() }
                if (process === started) process = null
                val message = when {
                    exitCode == 75 ->
                        "已有本机 Agent 在运行（退出码 75），请稍后重试或重启 App"
                    lastStartupError != null -> lastStartupError!!
                    else -> "本机 Agent 启动超时或已退出（退出码 $exitCode），请查看日志"
                }
                lastStartupError = message
                status = Status(State.ERROR, message)
                return status
            } catch (error: Throwable) {
                Log.e(TAG, "start failed", error)
                status = Status(State.ERROR, error.message ?: "启动失败")
                return status
            }
        }
        return Status(State.ERROR, lastStartupError ?: "本机 Agent 启动失败")
    }

    /**
     * Restart the local Host when it is alive on paper but cannot serve.
     *
     * A frozen (SIGSTOP) process still holds its listening socket, the session
     * write locks and a live `local-connect.json`. Reconnecting to it can never
     * succeed, and `start()` used to short-circuit on "pid alive + port open",
     * so the app stayed in a fake connected state until a manual force-stop.
     * The probe completes a TLS handshake on the gateway port, which only the
     * live Node event loop can do.
     */
    fun restartIfUnresponsive(): Status = synchronized(lock) {
        val ownChild = currentPid(process)?.takeIf { it > 0 }
        val adopted = adoptedPid.takeIf { it > 0 }
        // The file is shared state: verify the pid still points at our Host
        // before any signal so PID reuse cannot kill an unrelated process.
        val fromFile = localConnect(quiet = true)?.pid
            ?.takeIf { it > 0 && isHostProcess(it) }
        val pid = ownChild ?: adopted ?: fromFile ?: 0
        if (pid <= 0 || !isPortOpen(GATEWAY_PORT)) {
            return start()
        }
        if (hostResponsive(pid, GATEWAY_PORT)) {
            Log.i(TAG, "host pid=$pid answered the responsiveness probe")
            return status
        }
        Log.w(TAG, "host pid=$pid is alive but not answering; restarting")
        if (isProcessStopped(pid)) {
            // SIGTERM queues behind the stop; SIGKILL is the only fast way out.
            sendSignal(pid, "-KILL")
            val deadline = System.currentTimeMillis() + 3_000
            while (isProcessAlive(pid) && System.currentTimeMillis() < deadline) {
                Thread.sleep(100)
            }
            process = null
            adoptedPid = 0
            adoptedBootId = null
            localConnectFile().delete()
            localConnectErrorFile().delete()
            status = Status(State.IDLE, "本机 Agent 无响应，已强制停止")
            return start()
        }
        stop()
        return start()
    }

    fun stop(): Status = synchronized(lock) {
        val current = process
        process = null
        val targets = linkedSetOf<Int>()
        currentPid(current)?.let(targets::add)
        localConnect(quiet = true)?.pid?.takeIf { it > 0 }?.let(targets::add)
        readHostLockPid()?.let(targets::add)
        if (adoptedPid > 0) targets += adoptedPid
        adoptedPid = 0
        adoptedBootId = null
        targets.remove(android.os.Process.myPid())
        val ownChild = currentPid(current)
        // Only kill pids that still look like our host. The child is trusted
        // even when /proc is unreadable for it.
        targets.removeAll { pid -> pid != ownChild && !isHostProcess(pid) }
        current?.let { runCatching { it.destroy() } }
        for (pid in targets) sendSignal(pid, "-TERM")
        // Draining DSH can take seconds while it flushes a streaming turn.
        // Keep the UI responsive and let a following start() join the drain.
        val job = Thread({
            // A Process handle from this process gets the precise wait; pids
            // from an adopted orphan are covered by /proc polling.
            if (current != null) {
                val exited = runCatching {
                    current.waitFor(10, java.util.concurrent.TimeUnit.SECONDS)
                }.getOrDefault(false)
                if (!exited) runCatching { current.destroyForcibly() }
            }
            finishStop(targets)
        }, "dsh-runtime-stop").apply { isDaemon = true }
        stopJob = job
        job.start()
        // The app asked for a stop; leaving a ready file would invite an adopt
        // of a dead pid on the next start.
        localConnectFile().delete()
        localConnectErrorFile().delete()
        status = Status(State.IDLE, "本机 Agent 已停止")
        status
    }

    /** Wait for SIGTERM, then force-kill anything that is still alive. */
    private fun finishStop(targets: Collection<Int>) {
        var pending = targets.filter { isProcessAlive(it) }
        val deadline = System.currentTimeMillis() + 10_000
        while (pending.isNotEmpty() && System.currentTimeMillis() < deadline) {
            Thread.sleep(150)
            pending = pending.filter { isProcessAlive(it) }
        }
        for (pid in pending) {
            Log.w(TAG, "DSH host pid=$pid did not exit in 10s; forcing kill")
            sendSignal(pid, "-KILL")
        }
        val killDeadline = System.currentTimeMillis() + 3_000
        var stubborn = pending.filter { isProcessAlive(it) }
        while (stubborn.isNotEmpty() && System.currentTimeMillis() < killDeadline) {
            Thread.sleep(100)
            stubborn = stubborn.filter { isProcessAlive(it) }
        }
    }

    fun localConnect(quiet: Boolean = false): LocalConnect? {
        val file = localConnectFile()
        if (!file.exists()) {
            if (!quiet) {
                Log.w(TAG, "local-connect missing: ${file.absolutePath}")
                Log.w(TAG, "home=${homeDir.absolutePath} children=${homeDir.list()?.joinToString().orEmpty()}")
                Log.w(TAG, "dsh children=${File(homeDir, ".dsh").list()?.joinToString().orEmpty()}")
            }
            return null
        }
        return runCatching {
            val json = JSONObject(file.readText())
            LocalConnect(
                host = json.optString("host", "127.0.0.1"),
                port = json.optInt("port", GATEWAY_PORT),
                path = json.optString("path", "/mobile"),
                fingerprint = json.getString("fingerprint"),
                code = json.getString("code"),
                expiresAt = json.optLong("expiresAt", 0),
                webUrl = json.optString("webUrl", "").ifEmpty { null },
                version = json.optInt("v", 1),
                pid = json.optInt("pid", 0),
                bootId = json.optString("bootId", "").ifEmpty { null },
                hostToken = json.optString("hostToken", "").ifEmpty { null },
                ready = json.optBoolean("ready", false),
            )
        }.getOrNull()
    }

    fun tailLog(maxLines: Int = 200): String {
        val host = readLog(logFile, maxLines)
        val pnpm = readLog(File(root, "pnpm-install.log"), maxLines)
        val parts = buildList {
            if (host.isNotBlank()) add(host)
            if (pnpm.isNotBlank()) add("== pnpm install ==\n$pnpm")
        }
        return parts.joinToString("\n")
    }

    private fun readLog(file: File, maxLines: Int): String {
        if (!file.exists()) return ""
        return runCatching {
            // host.log grows without rotation; read only the tail instead of
            // loading the whole file into memory (it can be tens of MB after
            // months of use).
            val maxBytes = 256 * 1024L
            RandomAccessFile(file, "r").use { handle ->
                val length = handle.length()
                val start = maxOf(0L, length - maxBytes)
                handle.seek(start)
                val bytes = ByteArray((length - start).toInt())
                handle.readFully(bytes)
                var lines = String(bytes, Charsets.UTF_8).split('\n')
                if (start > 0 && lines.isNotEmpty()) {
                    // The first line may start mid-record; drop it.
                    lines = lines.drop(1)
                }
                lines.takeLast(maxLines).joinToString("\n")
            }
        }.getOrDefault("")
    }

    fun statusMap(): Map<String, Any?> = status.toMap() + mapOf(
        "installed" to isInstalled,
        "codeGraphEnabled" to isCodeGraphEnabled(),
        "codeGraphInstalled" to File(codegraphDir, CODEGRAPH_ENTRY).exists(),
    )

    private fun localConnectFile() = File(homeDir, ".dsh/mobile-gateway/local-connect.json")

    private fun prepareDirectories() {
        for (dir in listOf(root, runtimeDir, libDir, binDir, gitDir, pyDir, tmpDir)) {
            if (!dir.exists() && !dir.mkdirs()) Log.w(TAG, "mkdir failed: $dir")
        }
    }

    private fun buildEnvironment(): Map<String, String> {
        val native = context.applicationInfo.nativeLibraryDir
        val libPath = listOf(libDir, File(gitDir, "lib"), File(pyDir, "usr/lib"))
            .joinToString(":") { it.absolutePath }
        val timeZone = runCatching { TimeZone.getDefault().id }.getOrDefault("UTC")
        val tz = if (timeZone.contains('/')) timeZone else "UTC"
        val env = mutableMapOf(
            "HOME" to homeDir.absolutePath,
            "DSH_HOME" to File(homeDir, ".dsh").absolutePath,
            "TMPDIR" to tmpDir.absolutePath,
            "TZ" to tz,
            "OPENSSL_CONF" to "/dev/null",
            "DSH_RG_PATH" to File(binDir, "rg").absolutePath,
            "DSH_NODE_BIN" to nodePath,
            "DSH_PNPM_JS" to File(runtimeDir, "pnpm/bin/pnpm.cjs").absolutePath,
            "PNPM_HOME" to File(root, "pnpm-home").also { it.mkdirs() }.absolutePath,
            "npm_config_virtual_store_dir_max_length" to "60",
            "LD_LIBRARY_PATH" to libPath,
            "PYTHONHOME" to File(pyDir, "usr").absolutePath,
            "SSL_CERT_FILE" to File(root, "cacert.pem").absolutePath,
            "NODE_EXTRA_CA_CERTS" to File(root, "cacert.pem").absolutePath,
            "PATH" to listOf(binDir, File(pyDir, "usr/bin"), File(gitDir, "bin"), File("/system/bin"))
                .joinToString(":") { it.absolutePath },
            "SHELL" to File(binDir, "bash").absolutePath,
            "TERM" to "xterm-256color",
            "COLORTERM" to "truecolor",
            // Termux git is built with the Termux prefix; point every helper
            // lookup at the bundled libexec directory instead.
            "GIT_EXEC_PATH" to File(gitDir, "libexec/git-core").absolutePath,
            "GIT_SSL_CAINFO" to File(root, "cacert.pem").absolutePath,
            "GIT_TERMINAL_PROMPT" to "0",
            // LibreOffice WASM discovers fonts under <data-dir>/fonts. Android
            // keeps them in /system/fonts, so expose /system as a data dir.
            "XDG_DATA_DIRS" to "/system:/usr/share",
            // Android cannot exec a JS shebang bin from app storage; define the
            // official CLIs as functions for every non-interactive bash.
            "BASH_ENV" to File(binDir, "dsh-env.sh").absolutePath,
            // Keep the embedded Node's own directory on the loader path as a fallback.
            "DSH_NATIVE_LIB_DIR" to native,
            "DSH_CODEGRAPH_DIR" to codegraphDir.absolutePath,
            "DSH_CODEGRAPH_ENTRY" to File(codegraphDir, CODEGRAPH_ENTRY).absolutePath,
            "DSH_CODEGRAPH_HOME" to codegraphHome.absolutePath,
            "DSH_CODEGRAPH_ENABLED" to if (isCodeGraphEnabled()) "1" else "0",
        )
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (!SecretStore.migrate(prefs)) {
            throw IllegalStateException("模型凭据加密失败，已拒绝以明文启动 Host")
        }
        val config = runCatching {
            prefs.getString("model_config", null)?.let(::JSONObject)
        }.getOrNull()
        val modelKey = config?.let { activeModelKey(prefs, it) } ?: modelApiKey()
        if (modelKey.isNotEmpty()) {
            env["DSH_MODEL_API_KEY"] = modelKey
            prefs.edit()
                .putString(ModelEndpoints.ENV_MODEL_KEY_FP, ModelEndpoints.fingerprint(modelKey))
                .apply()
        } else {
            prefs.edit().remove(ModelEndpoints.ENV_MODEL_KEY_FP).apply()
        }
        val searchKey = deepseekSearchKey()
        if (searchKey.isNotEmpty()) {
            env["DEEPSEEK_API_KEY"] = searchKey
            prefs.edit()
                .putString(ModelEndpoints.ENV_SEARCH_KEY_FP, ModelEndpoints.fingerprint(searchKey))
                .apply()
        } else {
            prefs.edit().remove(ModelEndpoints.ENV_SEARCH_KEY_FP).apply()
        }
        // Tell the gateway which credential refs this launch owns. DSH's
        // managed credentials file outranks the launch environment, so the
        // gateway drops stale managed copies before the first model request.
        if (modelKey.isNotEmpty()) {
            env["DSH_MOBILE_MODEL_KEY_STATE"] = "env"
        } else if (config != null) {
            env["DSH_MOBILE_MODEL_KEY_STATE"] = "none"
        }
        if (searchKey.isNotEmpty()) env["DSH_MOBILE_SEARCH_KEY_STATE"] = "env"
        return env
    }

    /**
     * The key the next Host will actually receive. Prefer the slot tied to the
     * saved configuration, then fall back to the legacy global key.
     */
    private fun activeModelKey(
        prefs: android.content.SharedPreferences,
        config: JSONObject,
    ): String {
        val slot = ModelEndpoints.providerSlot(
            config.optString("preset"),
            config.optString("api"),
            config.optString("baseURL"),
        )
        val slotKey = SecretStore.get(prefs, "model_key_$slot")
        return slotKey.ifEmpty {
            SecretStore.get(prefs, KEY_MODEL_API_KEY)
        }
    }

    private fun deepseekSearchKey(): String {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val explicit = SecretStore.get(prefs, "deepseek_search_api_key")
            .takeIf { it.isNotBlank() }
        if (explicit != null) return explicit
        val config = runCatching {
            prefs.getString("model_config", null)?.let(::JSONObject)
        }.getOrNull() ?: return ""
        return if (config.optBoolean("reuseModelKeyForSearch")) {
            activeModelKey(prefs, config)
        } else {
            ""
        }
    }

    /**
     * Provider-specific wire compatibility that pi-ai cannot infer from the
     * protocol alone. TeleAI's OpenAI gateway rejects the newer `developer`
     * role and uses Qwen-style `enable_thinking` instead of `reasoning_effort`.
     */
    private fun compatForBaseUrl(baseURL: String): org.json.JSONObject? {
        val host = runCatching {
            java.net.URI(baseURL).host.orEmpty().lowercase()
        }.getOrDefault("")
        if (host != "api-maas.teleai.com.cn" && !host.endsWith(".teleai.com.cn")) {
            return null
        }
        return org.json.JSONObject()
            .put("supportsDeveloperRole", false)
            .put("supportsStore", false)
            .put("supportsReasoningEffort", false)
            .put("thinkingFormat", "qwen")
    }

    /** Persist a model-provider overlay consumed by the next Host start. */
    fun writeModelConfig(config: org.json.JSONObject) {
        // Model entries may be plain ids (standard settings) or objects that
        // carry per-model metadata such as maxTokens (special edition).
        val models = linkedMapOf<String, org.json.JSONObject>()
        val currentModelId = config.optString("model").trim()
        currentModelId.takeIf { it.isNotEmpty() }?.let { id ->
            models[id] = org.json.JSONObject().put("id", id)
        }
        config.optJSONArray("models")?.let { array ->
            for (i in 0 until array.length()) {
                when (val item = array.opt(i)) {
                    is org.json.JSONObject -> {
                        val id = item.optString("id").trim()
                        if (id.isNotEmpty()) models[id] = item
                    }
                    is String -> {
                        val id = item.trim()
                        if (id.isNotEmpty()) models[id] = org.json.JSONObject().put("id", id)
                    }
                }
            }
        }
        val profile = org.json.JSONObject()
            .put("displayName", config.optString("name", "MAKERY Model"))
            .put("apiKeyEnv", "DSH_MODEL_API_KEY")
            .put("api", config.optString("api", "openai-completions"))
            .put("baseURL", config.optString("baseURL"))
        val modelArray = org.json.JSONArray()
        val providerCompat = compatForBaseUrl(config.optString("baseURL"))
        // Vision defaults on, but only the selected model is declared as
        // image-capable. Mixed catalogs often contain text-only models, and a
        // blanket declaration makes the provider reject image turns with 400.
        val vision = if (config.has("vision")) config.optBoolean("vision") else true
        // Providers may persist explicit capacity; absent values keep the
        // adapter's catalog/default behavior.
        val defaultContextWindow = config.optLong("contextWindow", 0L).takeIf { it > 0L } ?: 0L
        val defaultMaxTokens = config.optLong("maxTokens", 0L).takeIf { it > 0L } ?: 0L
        for ((id, meta) in models) {
            val entry = org.json.JSONObject()
                .put("id", id)
                .put("name", meta.optString("name", id).ifEmpty { id })
            val maxTokens = meta.optLong("maxTokens", 0L).takeIf { it > 0L } ?: defaultMaxTokens
            if (maxTokens > 0) entry.put("maxTokens", maxTokens)
            val contextWindow = meta.optLong("contextWindow", 0L).takeIf { it > 0L }
                ?: defaultContextWindow
            if (contextWindow > 0) entry.put("contextWindow", contextWindow)
            entry.put(
                "reasoningEfforts",
                org.json.JSONObject()
                    .put("off", org.json.JSONObject.NULL)
                    .put("low", "low")
                    .put("medium", "medium")
                    .put("high", "high"),
            )
            if (vision && id == currentModelId) {
                entry.put("input", org.json.JSONArray().put("text").put("image"))
            }
            if (providerCompat != null) {
                entry.put("compat", org.json.JSONObject(providerCompat.toString()))
            }
            modelArray.put(entry)
        }
        profile.put("models", modelArray)
        val root = org.json.JSONArray()
            .put(
                org.json.JSONObject()
                    .put("id", "llm-pi-ai")
                    .put(
                        "config",
                        org.json.JSONObject().put(
                            "providers",
                            org.json.JSONObject().put("local", profile),
                        ),
                    ),
            )
            .put(
                org.json.JSONObject()
                    .put("id", "agent-default-model")
                    .put(
                        "config",
                        org.json.JSONObject()
                            .put("provider", "local")
                            .put("model", config.optString("model")),
                    ),
            )
        val temp = File(modelConfigFile.parentFile, "${modelConfigFile.name}.tmp")
        temp.parentFile?.mkdirs()
        java.io.FileOutputStream(temp).use { output ->
            output.write(root.toString(2).toByteArray(Charsets.UTF_8))
            output.flush()
            output.fd.sync()
        }
        if (!temp.renameTo(modelConfigFile)) {
            temp.copyTo(modelConfigFile, overwrite = true)
            temp.delete()
        }
    }

    fun clearModelConfig() {
        if (modelConfigFile.exists()) modelConfigFile.delete()
    }

    fun isCodeGraphEnabled(): Boolean =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getBoolean(KEY_CODEGRAPH_ENABLED, false)

    /**
     * Persist the CodeGraph switch. The MCP entry is generated at the next
     * Host start; disabling removes it immediately so a later start cannot
     * resurrect the server. Existing workspace indexes are intentionally kept.
     */
    fun setCodeGraphEnabled(enabled: Boolean) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_CODEGRAPH_ENABLED, enabled)
            .commit()
        if (!enabled) {
            codegraphConfigFile.delete()
            refreshCodeGraphInstructions(false)
        }
    }

    fun codeGraphInfo(): Map<String, Any?> {
        val installedVersion = runCatching { codegraphMarker.readText().trim() }
            .getOrDefault("")
        return mapOf(
            "enabled" to isCodeGraphEnabled(),
            "installed" to File(codegraphDir, CODEGRAPH_ENTRY).exists(),
            "version" to CODEGRAPH_VERSION,
            "installedVersion" to installedVersion,
            "componentBytes" to (codegraphBytesCache ?: directorySize(codegraphDir).also {
                codegraphBytesCache = it
            }),
            "indexBytes" to 0L,
            "entry" to File(codegraphDir, CODEGRAPH_ENTRY).absolutePath,
        )
    }

    /** Remove the extracted component; the next enable extracts it again. */
    fun deleteCodeGraphComponent(): Boolean {
        if (isCodeGraphEnabled()) return false
        codegraphConfigFile.delete()
        val removed = !codegraphDir.exists() || codegraphDir.deleteRecursively()
        codegraphBytesCache = null
        return removed
    }

    private fun installCodeGraphIfNeeded() {
        if (!isCodeGraphEnabled()) return
        val installedVersion = runCatching { codegraphMarker.readText().trim() }
            .getOrDefault("")
        val entry = File(codegraphDir, CODEGRAPH_ENTRY)
        if (installedVersion == CODEGRAPH_VERSION && entry.exists()) {
            writeCodeGraphShim(entry)
            return
        }
        runCatching {
            codegraphHome.mkdirs()
            if (codegraphDir.exists() && !codegraphDir.deleteRecursively()) {
                error("无法清理旧的代码图谱组件")
            }
            unzipAsset(CODEGRAPH_ASSET, codegraphDir)
            codegraphBytesCache = null
            if (!entry.exists()) {
                error("代码图谱资产缺少 ${CODEGRAPH_ENTRY}")
            }
            val assetVersion = File(codegraphDir, "VERSION")
                .takeIf { it.exists() }
                ?.readText()
                ?.trim()
                .orEmpty()
            codegraphMarker.writeText(assetVersion.ifEmpty { CODEGRAPH_VERSION })
            writeCodeGraphShim(entry)
            Log.i(TAG, "CodeGraph ${CODEGRAPH_VERSION} extracted to ${codegraphDir.absolutePath}")
        }.onFailure { error ->
            Log.w(TAG, "CodeGraph install failed", error)
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_CODEGRAPH_ENABLED, false)
                .apply()
            codegraphConfigFile.delete()
            refreshCodeGraphInstructions(false)
        }
    }

    /** Generate the MCP overlay only while the feature is enabled. */
    private fun refreshCodeGraphOverlay() {
        if (!isCodeGraphEnabled()) {
            codegraphConfigFile.delete()
            refreshCodeGraphInstructions(false)
            return
        }
        val entry = File(codegraphDir, CODEGRAPH_ENTRY)
        if (!entry.exists()) {
            Log.w(TAG, "CodeGraph enabled but component is missing")
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_CODEGRAPH_ENABLED, false)
                .apply()
            codegraphConfigFile.delete()
            refreshCodeGraphInstructions(false)
            return
        }
        codegraphHome.mkdirs()
        val libPath = listOf(libDir, File(gitDir, "lib"), File(pyDir, "usr/lib"))
            .joinToString(":") { it.absolutePath }
        val path = listOf(binDir, File(pyDir, "usr/bin"), File(gitDir, "bin"), File("/system/bin"))
            .joinToString(":") { it.absolutePath }
        val env = linkedMapOf(
            "LD_LIBRARY_PATH" to libPath,
            "HOME" to homeDir.absolutePath,
            "TMPDIR" to tmpDir.absolutePath,
            "PATH" to path,
            "CODEGRAPH_TELEMETRY" to "0",
            "CODEGRAPH_NO_UPDATE_CHECK" to "1",
            "DO_NOT_TRACK" to "1",
            "CODEGRAPH_KERNEL" to "0",
            "CODEGRAPH_NO_DAEMON" to "1",
            "CODEGRAPH_QUERY_POOL_SIZE" to "0",
            "CODEGRAPH_PARSE_WORKERS" to "2",
            "CODEGRAPH_PARSE_TIMEOUT_MS" to "30000",
        )
        val args = listOf(
            "--liftoff-only",
            "--disable-warning=ExperimentalWarning",
            "--max-semi-space-size=16",
            entry.absolutePath,
            "serve",
            "--mcp",
            "--no-telemetry",
        )
        val yaml = buildString {
            appendLine("- insert:")
            appendLine("    - id: mcp-codegraph")
            appendLine("      name: '@deepseek-ai/dsh-mcp-client'")
            appendLine("      config:")
            appendLine("        serverName: codegraph")
            appendLine("        transport: stdio")
            appendLine("        command: ${yamlQuote(nodePath)}")
            appendLine("        args:")
            for (arg in args) appendLine("          - ${yamlQuote(arg)}")
            appendLine("        cwd: ${yamlQuote(codegraphHome.absolutePath)}")
            appendLine("        env:")
            for ((key, value) in env) appendLine("          $key: ${yamlQuote(value)}")
            appendLine("        toolCallTimeoutMs: 180000")
        }
        runCatching {
            writeAtomically(codegraphConfigFile, yaml)
            refreshCodeGraphInstructions(true)
        }.onFailure { error ->
            Log.w(TAG, "write CodeGraph overlay failed", error)
            codegraphConfigFile.delete()
            refreshCodeGraphInstructions(false)
        }
    }

    private fun refreshCodeGraphInstructions(enabled: Boolean) {
        val file = File(homeDir, ".dsh/AGENTS.md")
        val begin = "<!-- dsh-mobile-codegraph:begin -->"
        val end = "<!-- dsh-mobile-codegraph:end -->"
        val existing = runCatching { if (file.exists()) file.readText() else "" }
            .getOrDefault("")
        val block = """
            $begin
            ## 代码图谱（CodeGraph）

            - 先调用 `mcp__codegraph__codegraph_explore`，并把当前会话工作区的绝对路径作为 `projectPath`。
            - 默认信任图谱结果；涉及动态分发（eval、反射、依赖注入、字符串拼装方法名）或框架约定入口时，回读源码或用 grep 补查。
            - 修改前把爆炸半径当作下界；高风险改动先回读源码。
            - 工具返回 `⚠️` 陈旧横幅时，直接 Read 被点名的文件。
            - 工作区没有 `.codegraph/` 时使用内置工具，不要自行初始化。
            $end
        """.trimIndent()
        val cleaned = Regex(
            Regex.escape(begin) + ".*?" + Regex.escape(end) + "\\n?",
            RegexOption.DOT_MATCHES_ALL,
        ).replace(existing, "").trimEnd()
        val content = when {
            enabled && cleaned.isBlank() -> block + "\n"
            enabled -> cleaned + "\n\n" + block + "\n"
            cleaned.isBlank() -> ""
            else -> cleaned + "\n"
        }
        runCatching {
            if (content.isBlank()) {
                if (file.exists() && file.readText().isBlank()) file.delete()
            } else {
                file.parentFile?.mkdirs()
                writeAtomically(file, content)
            }
        }
    }

    private fun writeCodeGraphShim(entry: File) {
        val file = File(binDir, "codegraph")
        val content = """
            #!/system/bin/sh
            # Generated by DshRuntime; rewritten on every app start.
            NODE=${shellQuote(nodePath)}
            ENTRY=${shellQuote(entry.absolutePath)}
            ROOT=${'$'}(cd "${'$'}(dirname "${'$'}0")/.." && pwd)
            if [ -n "${'$'}LD_LIBRARY_PATH" ]; then
                LD_LIBRARY_PATH="${'$'}ROOT/lib:${'$'}ROOT/git/lib:${'$'}ROOT/py/usr/lib:${'$'}LD_LIBRARY_PATH"
            else
                LD_LIBRARY_PATH="${'$'}ROOT/lib:${'$'}ROOT/git/lib:${'$'}ROOT/py/usr/lib"
            fi
            export LD_LIBRARY_PATH
            export HOME="${'$'}ROOT/runtime/home"
            export TMPDIR="${'$'}ROOT/tmp"
            export CODEGRAPH_KERNEL=0
            export CODEGRAPH_NO_DAEMON=1
            export CODEGRAPH_TELEMETRY=0
            export CODEGRAPH_NO_UPDATE_CHECK=1
            export DO_NOT_TRACK=1
            exec "${'$'}NODE" --liftoff-only --disable-warning=ExperimentalWarning --max-semi-space-size=16 "${'$'}ENTRY" "${'$'}@"
        """.trimIndent() + "\n"
        runCatching {
            file.writeText(content)
            file.setExecutable(true, false)
        }.onFailure { Log.w(TAG, "write codegraph shim failed", it) }
    }

    private fun yamlQuote(value: String): String =
        "'" + value.replace("'", "''") + "'"

    private fun writeAtomically(file: File, content: String) {
        val temp = File(file.parentFile, "${file.name}.tmp")
        temp.parentFile?.mkdirs()
        java.io.FileOutputStream(temp).use { output ->
            output.write(content.toByteArray(Charsets.UTF_8))
            output.flush()
            output.fd.sync()
        }
        if (!temp.renameTo(file)) {
            temp.copyTo(file, overwrite = true)
            temp.delete()
        }
    }

    private fun directorySize(dir: File): Long {
        if (!dir.exists()) return 0L
        return dir.walkTopDown()
            .filter { it.isFile }
            .sumOf { it.length() }
    }

    /** Rewrite the saved overlay so runtime upgrades pick up new defaults. */
    private fun refreshModelConfigOverlay() {
        runCatching {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val raw = prefs.getString("model_config", null) ?: return
            val config = org.json.JSONObject(raw)
            val base = config.optString("baseURL")
            // The built-in local GGUF endpoint was removed from the app build.
            // Drop a saved route that points at the old loopback server so an
            // upgraded install does not keep sending chat requests nowhere.
            if (base.startsWith("http://127.0.0.1:18321") ||
                base.startsWith("http://localhost:18321")
            ) {
                prefs.edit()
                    .remove("model_config")
                    .remove("model_api_key")
                    .remove("deepseek_search_api_key")
                    .apply()
                clearModelConfig()
                return
            }
            writeModelConfig(config)
        }
    }

    private fun modelApiKey(): String =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .let { prefs -> SecretStore.get(prefs, KEY_MODEL_API_KEY) }
            .takeIf { it.isNotBlank() }
            ?: ""

    private fun dshVersion(): String? = runCatching {
        val pkg = JSONObject(File(dshDir, "package.json").readText())
        pkg.optString("version", null)
    }.getOrNull()

    private fun resolveAbiAssetDir(): String {
        val abi = Build.SUPPORTED_ABIS.firstOrNull().orEmpty()
        return when {
            abi.startsWith("arm64") -> "arm64-v8a"
            abi.startsWith("x86_64") -> "x86_64"
            else -> "arm64-v8a"
        }
    }

    private fun unzipAsset(assetName: String, target: File) {
        target.mkdirs()
        context.assets.open(assetName).use { raw ->
            ZipInputStream(raw.buffered()).use { zip ->
                while (true) {
                    val entry = zip.nextEntry ?: break
                    val outFile = File(target, entry.name)
                    val absTarget = target.absolutePath + File.separator
                    if (!outFile.absolutePath.startsWith(absTarget)) {
                        throw IllegalStateException("zip entry escapes target: ${entry.name}")
                    }
                    if (entry.isDirectory) {
                        outFile.mkdirs()
                    } else {
                        outFile.parentFile?.mkdirs()
                        // A dangling symlink left by an older install would make
                        // FileOutputStream fail with ENOENT.
                        if (runCatching { java.nio.file.Files.isSymbolicLink(outFile.toPath()) }
                                .getOrDefault(false)
                        ) {
                            runCatching { outFile.delete() }
                        }
                        FileOutputStream(outFile).use { output -> zip.copyTo(output) }
                        makeExecutable(outFile)
                    }
                    zip.closeEntry()
                }
            }
        }
    }

    private fun copyAsset(assetName: String, target: File) {
        target.parentFile?.mkdirs()
        context.assets.open(assetName).use { input: InputStream ->
            FileOutputStream(target).use { output -> input.copyTo(output) }
        }
    }

    /** Version of a package directory, or null when it is absent/unreadable. */
    private fun packageVersion(dir: File): String? = runCatching {
        val file = File(dir, "package.json")
        if (!file.isFile) return@runCatching null
        JSONObject(file.readText()).optString("version").takeIf { it.isNotEmpty() }
    }.getOrNull()

    /**
     * Refresh the support files of an existing local profile without touching
     * user data (`cordis.patch.yml`, sessions, credentials). Dependencies are
     * merged so a previously installed plugin is not dropped.
     */
    private fun mergeProfileSupport(stage: File) {
        val stagedProfile = File(stage, "home/.dsh/profiles/local")
        val liveProfile = File(homeDir, ".dsh/profiles/local")
        if (!stagedProfile.isDirectory) return
        liveProfile.mkdirs()
        val stagedPkg = File(stagedProfile, "package.json")
        val livePkg = File(liveProfile, "package.json")
        if (stagedPkg.exists() && livePkg.exists()) {
            runCatching {
                val live = JSONObject(livePkg.readText())
                val staged = JSONObject(stagedPkg.readText())
                val deps = live.optJSONObject("dependencies") ?: JSONObject()
                staged.optJSONObject("dependencies")?.let { incoming ->
                    for (key in incoming.keys()) deps.put(key, incoming.get(key))
                }
                live.put("dependencies", deps)

                // Bundle lists are part of the runtime contract: a new zip may
                // add official bundles (session search, agent teams, market...).
                // Merge them in staged order and keep user-added bundles after.
                val stagedBundles = staged.optJSONObject("dsh")
                    ?.optJSONObject("profile")
                    ?.optJSONArray("bundles")
                if (stagedBundles != null) {
                    val liveDsh = live.optJSONObject("dsh") ?: JSONObject()
                    val liveProfile = liveDsh.optJSONObject("profile") ?: JSONObject()
                    val oldBundles = liveProfile.optJSONArray("bundles") ?: JSONArray()
                    val merged = JSONArray()
                    val seen = mutableSetOf<String>()
                    for (i in 0 until stagedBundles.length()) {
                        val bundle = stagedBundles.optString(i)
                        if (bundle.isNotEmpty() && seen.add(bundle)) merged.put(bundle)
                    }
                    for (i in 0 until oldBundles.length()) {
                        val bundle = oldBundles.optString(i)
                        if (bundle.isNotEmpty() && seen.add(bundle)) merged.put(bundle)
                    }
                    liveProfile.put("bundles", merged)
                    liveDsh.put("profile", liveProfile)
                    live.put("dsh", liveDsh)
                } else if (!live.has("dsh")) {
                    live.put("dsh", staged.get("dsh"))
                }
                livePkg.writeText(live.toString(2))
            }.onFailure { Log.w(TAG, "merge package.json failed", it) }
        } else if (stagedPkg.exists()) {
            stagedPkg.copyTo(livePkg, overwrite = true)
        }
        // The bundled gateway must match the runtime zip even when the offline
        // pnpm install is skipped or fails. Without this, an APK upgrade with a
        // new gateway silently keeps the old package in node_modules, so session
        // fixes appear to have no effect. pnpm still runs afterwards and may
        // replace the tree; on failure it restores the backup that now carries
        // the bundled gateway.
        val stagedGateway = File(stagedProfile, "node_modules/@local/dsh-mobile-gateway")
        val liveGateway = File(liveProfile, "node_modules/@local/dsh-mobile-gateway")
        val stagedVersion = packageVersion(stagedGateway)
        val liveVersion = packageVersion(liveGateway)
        if (stagedGateway.isDirectory && stagedVersion != null && stagedVersion != liveVersion) {
            Log.i(TAG, "bundled gateway ${liveVersion ?: "missing"} -> $stagedVersion")
            if (liveGateway.exists() && !liveGateway.deleteRecursively()) {
                Log.w(TAG, "could not remove old gateway package at ${liveGateway.absolutePath}")
            }
            copyDirectory(stagedGateway, liveGateway)
        }
        for (name in listOf("gateway.tgz", ".npmrc", "pnpm-workspace.yaml")) {
            val source = File(stagedProfile, name)
            if (source.exists()) source.copyTo(File(liveProfile, name), overwrite = true)
        }
        // The offline pnpm metadata cache lives under home; an existing home
        // does not get it from the normal preserve path.
        val stagedCache = File(stage, "home/.cache/pnpm/v12")
        if (stagedCache.isDirectory) {
            copyDirectory(stagedCache, File(homeDir, ".cache/pnpm/v12"))
        }
    }

    /**
     * Rebuild the local profile's node_modules with the bundled pnpm and the
     * device-local store. The prebuilt tree is restored when this fails, so a
     * missing store or no network never prevents the Host from starting.
     */
    /**
     * 0.1.46-era builds wrote the bundled gateway resolution under the
     * `@leichtgewicht/ip-codec` key. pnpm rejects that shape with
     * ERR_PNPM_RESOLUTION_SHAPE_MISMATCH, so every APK upgrade silently skipped
     * plugin provisioning. Repair exactly that block in place; other user
     * plugin entries stay untouched.
     */
    private fun repairCorruptProfileLock(profile: File) {
        val lock = File(profile, "pnpm-lock.yaml")
        if (!lock.isFile) return
        val text = runCatching { lock.readText(Charsets.UTF_8) }.getOrNull() ?: return
        val corrupt = "  '@leichtgewicht/ip-codec@2.0.5':\n" +
            "    resolution: {integrity: sha512-JINM7mrLGrGKcBpKc0EpwF6zlSN7pIr1Jssld7cmqjRnmiU7HSPfaHn4n8l//XWipOhIsWwszBeQMMVISDjz8w==, tarball: file:gateway.tgz}\n" +
            "    version: 0.1.46\n" +
            "    engines: {dsh: '>=0.2.1-alpha.1 <0.3.0', node: '>=22'}"
        if (!text.contains(corrupt)) return
        val integrity = runCatching { sha512Base64(File(profile, "gateway.tgz")) }
            .getOrNull() ?: return
        val version = packageVersion(File(profile, "node_modules/@local/dsh-mobile-gateway"))
            ?: "0.1.51"
        val replacement = "  '@leichtgewicht/ip-codec@2.0.5':\n" +
            "    resolution: {integrity: sha512-Vo+PSpZG2/fmgmiNzYK9qWRh8h/CHrwD0mo1h1DzL4yzHNSfWYujGTYsWGreD000gcgmZ7K4Ys6Tx9TxtsKdDw==}\n" +
            "\n" +
            "  '@local/dsh-mobile-gateway@file:gateway.tgz':\n" +
            "    resolution: {integrity: sha512-$integrity, tarball: file:gateway.tgz}\n" +
            "    version: $version\n" +
            "    engines: {dsh: '>=0.2.1-alpha.1 <0.3.0', node: '>=22'}"
        runCatching { lock.writeText(text.replace(corrupt, replacement), Charsets.UTF_8) }
            .onSuccess { Log.i(TAG, "repaired corrupt profile pnpm-lock gateway entry") }
            .onFailure { Log.w(TAG, "repair profile pnpm-lock failed", it) }
    }

    private fun sha512Base64(file: File): String? {
        if (!file.isFile) return null
        val digest = MessageDigest.getInstance("SHA-512")
        file.inputStream().use { stream ->
            val buffer = ByteArray(8192)
            while (true) {
                val read = stream.read(buffer)
                if (read <= 0) break
                digest.update(buffer, 0, read)
            }
        }
        return Base64.encodeToString(digest.digest(), Base64.NO_WRAP)
    }

    private fun provisionPlugins() {
        val profile = File(homeDir, ".dsh/profiles/local")
        if (!File(profile, "package.json").exists() || !File(profile, "gateway.tgz").exists()) return
        repairCorruptProfileLock(profile)
        val modules = File(profile, "node_modules")
        val backup = File(profile, "node_modules.prebuilt")
        if (backup.exists()) backup.deleteRecursively()
        if (modules.exists()) {
            if (!modules.renameTo(backup)) {
                copyDirectory(modules, backup)
                modules.deleteRecursively()
            }
        }
        val log = File(root, "pnpm-install.log")
        Log.i(TAG, "pnpm install starting (prefer-offline)")
        var exit = -1
        val ok = try {
            val builder = ProcessBuilder(pnpmLauncher, "install", "--prefer-offline", "--reporter=append-only")
                .directory(profile)
                .redirectErrorStream(true)
            val env = builder.environment()
            env["HOME"] = homeDir.absolutePath
            env["TMPDIR"] = tmpDir.absolutePath
            env["PATH"] = listOf(binDir, File("/system/bin")).joinToString(":")
            env["LD_LIBRARY_PATH"] = listOf(libDir, File(gitDir, "lib"), File(pyDir, "usr/lib"))
                .joinToString(":")
            env["OPENSSL_CONF"] = "/dev/null"
            env["NODE_EXTRA_CA_CERTS"] = File(root, "cacert.pem").absolutePath
            env["SSL_CERT_FILE"] = File(root, "cacert.pem").absolutePath
            env["PNPM_HOME"] = File(root, "pnpm-home").also { it.mkdirs() }.absolutePath
            env["npm_config_virtual_store_dir_max_length"] = "60"
            val process = builder.start()
            Thread({
                runCatching { log.outputStream().buffered().use { process.inputStream.copyTo(it) } }
            }).apply { isDaemon = true; name = "dsh-pnpm-log" }.start()
            val finished = process.waitFor(180, java.util.concurrent.TimeUnit.SECONDS)
            if (!finished) {
                process.destroyForcibly()
                false
            } else {
                exit = process.exitValue()
                exit == 0 && File(modules, "@local/dsh-mobile-gateway").exists()
            }
        } catch (error: Throwable) {
            Log.w(TAG, "pnpm install failed", error)
            false
        }
        Log.i(TAG, "pnpm install exit=$exit gateway=${File(modules, "@local/dsh-mobile-gateway").exists()}")
        if (ok) {
            backup.deleteRecursively()
            Log.i(TAG, "plugin profile provisioned")
        } else {
            if (modules.exists()) modules.deleteRecursively()
            if (backup.exists()) {
                if (!backup.renameTo(modules)) copyDirectory(backup, modules)
            }
            Log.w(TAG, "pnpm install failed; restored prebuilt node_modules")
        }
    }

    private fun makeExecutable(file: File) {
        val name = file.name
        if (name.endsWith(".node") || name.endsWith(".so") || name == "git" ||
            name == "less" || file.parentFile?.name == "bin"
        ) {
            file.setExecutable(true, false)
        }
    }

    private fun linkAll() {
        linkLibraries()
        linkBinaryShim("node", nodePath)
        linkBinaryShim("bash", bashPath)
        linkBinaryShim("git", gitPath)
        linkBinaryShim("rg", rgPath)
        linkBinaryShim("python", pythonLauncher)
        linkBinaryShim("python3", pythonLauncher)
        linkBinaryShim("pnpm", pnpmLauncher)
        linkGitHelpers()
        linkPython()
    }

    /**
     * Write the small files that make the bundled toolchain behave on Android:
     * a default git identity (commits otherwise fail with "no email was given")
     * and the BASH_ENV hook that exposes `dsh` / `dsoffice` without an
     * executable JS shim (Android refuses to exec those from app storage).
     */
    private fun writeSupportFiles() {
        writeShellEnvironment()
        val gitConfig = File(homeDir, ".gitconfig")
        val existing = runCatching { if (gitConfig.exists()) gitConfig.readText() else "" }
            .getOrDefault("")
        if (existing.contains(Regex("(?m)^\\s*\\[user\\]"))) return
        val defaults = buildString {
            if (existing.isNotBlank()) {
                append(existing.trimEnd())
                append('\n')
            }
            append(
                """
                [user]
                    name = MAKERY
                    email = dsh-mobile@localhost
                [init]
                    defaultBranch = main
                [core]
                    autocrlf = false

                """.trimIndent(),
            )
        }
        runCatching { gitConfig.writeText(defaults) }
            .onFailure { Log.w(TAG, "write .gitconfig failed", it) }
    }

    private fun writeShellEnvironment() {
        // Termux bash ignores BASH_ENV when invoked as `bash -c`, which is how
        // DSH's bash tool runs commands. Executable PATH shims are the reliable
        // interface; BASH_ENV stays for script-file invocations.
        writeShim(
            "dsh",
            File(dshDir, "node_modules/@deepseek-ai/dsh/lib/bin.js").absolutePath,
        )
        writeShim(
            "dsoffice",
            File(dshDir, "node_modules/@deepseek-ai/libreoffice-kit/lib/cli.js").absolutePath,
        )
        val file = File(binDir, "dsh-env.sh")
        val content = """
            # Sourced by non-interactive bash when it runs a script file.
            # `bash -c` ignores BASH_ENV on Termux, so bin/dsh and bin/dsoffice
            # are the primary interface.
            dsh() { "${'$'}DSH_NODE_BIN" --expose-internals "${'$'}DSH_HOME/../../dsh/node_modules/@deepseek-ai/dsh/lib/bin.js" "${'$'}@"; }
            dsoffice() { "${'$'}DSH_NODE_BIN" "${'$'}DSH_HOME/../../dsh/node_modules/@deepseek-ai/libreoffice-kit/lib/cli.js" "${'$'}@"; }
        """.trimIndent() + "\n"
        runCatching { file.writeText(content) }
            .onFailure { Log.w(TAG, "write dsh-env.sh failed", it) }
    }

    private fun writeShim(name: String, entry: String) {
        val file = File(binDir, name)
        val content = """
            #!/system/bin/sh
            # Generated by DshRuntime; rewritten on every app start.
            NODE=${shellQuote(nodePath)}
            ENTRY=${shellQuote(entry)}
            ROOT=${'$'}(cd "${'$'}(dirname "${'$'}0")/.." && pwd)
            if [ -n "${'$'}LD_LIBRARY_PATH" ]; then
                LD_LIBRARY_PATH="${'$'}ROOT/lib:${'$'}ROOT/git/lib:${'$'}ROOT/py/usr/lib:${'$'}LD_LIBRARY_PATH"
            else
                LD_LIBRARY_PATH="${'$'}ROOT/lib:${'$'}ROOT/git/lib:${'$'}ROOT/py/usr/lib"
            fi
            export LD_LIBRARY_PATH
            exec "${'$'}NODE" --expose-internals "${'$'}ENTRY" "${'$'}@"
        """.trimIndent() + "\n"
        runCatching {
            file.writeText(content)
            file.setExecutable(true, false)
        }.onFailure { Log.w(TAG, "write $name shim failed", it) }
    }

    private fun shellQuote(value: String): String =
        "'" + value.replace("'", "'\\''") + "'"

    /** Rename versioned libs back to the SONAMEs expected by Termux binaries. */
    private fun linkLibraries() {
        val native = File(context.applicationInfo.nativeLibraryDir)
        val links = mapOf(
            "libc++_shared.so" to "libcxxshared.so",
            "libcares.so" to "libcares.so",
            "libcrypto.so.3" to "libcrypto3.so",
            "libssl.so.3" to "libssl3.so",
            "libicui18n.so.78" to "libicui18n78.so",
            "libicuuc.so.78" to "libicuuc78.so",
            "libicudata.so.78" to "libicudata78.so",
            "libsqlite3.so" to "libsqlite3.so",
            "libz.so.1" to "libz1.so",
            "libreadline.so.8" to "libreadline8.so",
            "libncursesw.so.6" to "libncursesw6.so",
            "libandroid-support.so" to "libandroidsupport.so",
        )
        for ((name, packaged) in links) {
            val target = File(native, packaged)
            if (!target.exists()) continue
            linkFile(File(libDir, name), target)
        }
    }

    private fun linkGitHelpers() {
        val libexec = File(gitDir, "libexec/git-core")
        if (!libexec.isDirectory) return
        val multiCall = File(libexec, "git")
        val multiCallSize = multiCall.length()
        val linked = mutableSetOf<String>()
        val names = File(gitDir, "gitcore-names.txt")
        if (names.exists()) {
            names.readLines().filter { it.isNotBlank() }.forEach { name ->
                val helper = File(libexec, name)
                if (helper.isFile &&
                    (multiCallSize <= 0L || helper.length() != multiCallSize)
                ) {
                    // Distinct binaries (git-remote-https) and scripts must
                    // keep their own bytes; zip extraction drops the exec bit.
                    ensureExecutable(helper)
                } else {
                    linkFile(helper, File(gitPath))
                }
                linked.add(name)
            }
        }
        // Dashed helpers that are absent from the name list (notably
        // git-remote-https) ship as regular files without an execute bit.
        // Android refuses to exec them from app storage, so give real files
        // the execute bit; multi-call copies become links to the git shim.
        libexec.listFiles()?.forEach { file ->
            if (!file.isFile || file.name in linked) return@forEach
            if (runCatching { java.nio.file.Files.isSymbolicLink(file.toPath()) }
                    .getOrDefault(false)
            ) {
                return@forEach
            }
            if (isElf(file) && (multiCallSize <= 0L || file.length() == multiCallSize)) {
                linkFile(file, File(gitPath))
            } else {
                ensureExecutable(file)
            }
        }
    }

    private fun ensureExecutable(file: File) {
        runCatching { file.setExecutable(true, false) }
            .onFailure { Log.w(TAG, "chmod failed: ${file.name}", it) }
    }

    private fun isElf(file: File): Boolean = runCatching {
        file.inputStream().use { input ->
            val magic = ByteArray(4)
            input.read(magic) == 4 &&
                magic[0] == 0x7f.toByte() &&
                magic[1] == 'E'.code.toByte() &&
                magic[2] == 'L'.code.toByte() &&
                magic[3] == 'F'.code.toByte()
        }
    }.getOrDefault(false)

    private fun linkPython() {
        val native = File(context.applicationInfo.nativeLibraryDir)
        val lib = File(native, "libpython314.so")
        if (lib.exists()) {
            linkFile(File(pyDir, "usr/lib/libpython3.14.so"), lib)
        }
    }

    private fun linkBinaryShim(name: String, target: String) {
        linkFile(File(binDir, name), File(target))
    }

    private fun linkFile(link: File, target: File) {
        link.parentFile?.mkdirs()
        val canonical = runCatching { link.canonicalPath }.getOrNull()
        if (canonical == target.absolutePath) return
        runCatching { link.delete() }
        try {
            android.system.Os.symlink(target.absolutePath, link.absolutePath)
        } catch (error: Throwable) {
            Log.w(TAG, "symlink failed: $link -> $target", error)
        }
    }

    private fun copyDirectory(source: File, target: File) {
        if (!source.isDirectory) return
        target.mkdirs()
        source.listFiles()?.forEach { child ->
            val out = File(target, child.name)
            if (child.isDirectory) copyDirectory(child, out)
            else {
                out.parentFile?.mkdirs()
                child.copyTo(out, overwrite = true)
                makeExecutable(out)
            }
        }
    }

    private fun copyLogs(process: Process) {
        Thread {
            runCatching {
                logFile.parentFile?.mkdirs()
                val stamp = java.text.SimpleDateFormat("MM-dd HH:mm:ss", java.util.Locale.US)
                    .format(java.util.Date())
                logFile.appendText("\n--- $stamp host start ---\n")
                java.io.FileOutputStream(logFile, true).buffered().use { output ->
                    process.inputStream.copyTo(output)
                }
            }
        }.apply { isDaemon = true; name = "dsh-runtime-log" }.start()
    }

    /** A ready host left by a previous app process that still serves 9450. */
    private fun adoptedHost(): LocalConnect? {
        val info = localConnect(quiet = true) ?: return null
        if (info.version < 2 || !info.ready || info.pid <= 0) return null
        if (!isHostProcess(info.pid)) {
            Log.w(TAG, "local-connect pid=${info.pid} is not a DSH host; ignoring")
            return null
        }
        if (isProcessStopped(info.pid)) {
            Log.w(TAG, "local-connect pid=${info.pid} is frozen; refusing to adopt it")
            return null
        }
        if (!isPortOpen(info.port)) {
            Log.w(TAG, "local-connect pid=${info.pid} is alive but the port is closed")
            return null
        }
        adoptedPid = info.pid
        adoptedBootId = info.bootId
        return info
    }

    private fun cleanupStaleHosts() {
        // Scan /proc as the primary source: local-connect.json or host.lock may
        // be missing/stale even while a detached host still holds the gateway
        // lock and the ports.
        val pids = scanHostPids().toMutableSet()
        localConnect(quiet = true)?.pid?.takeIf { it > 0 }?.let(pids::add)
        readHostLockPid()?.let(pids::add)
        pids.remove(android.os.Process.myPid())
        pids.removeAll { !isHostProcess(it) }
        if (pids.isNotEmpty()) {
            Log.w(TAG, "cleaning up stale DSH hosts: ${pids.joinToString()}")
            terminateHosts(pids)
        }
        localConnectFile().delete()
        localConnectErrorFile().delete()
        clearNonHostHostLock()
    }

    /** Poll for a ready host left behind by the previous app process. */
    private fun waitForAdoptableHost(timeoutMs: Long): LocalConnect? {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < deadline) {
            adoptedHost()?.let { return it }
            Thread.sleep(200)
        }
        return null
    }

    /** Live DSH hosts launched from this app's runtime root, discovered via /proc. */
    private fun scanHostPids(): Set<Int> {
        val pids = linkedSetOf<Int>()
        val proc = File("/proc")
        val entries = proc.listFiles() ?: return pids
        for (entry in entries) {
            val pid = entry.name.toIntOrNull() ?: continue
            if (pid == android.os.Process.myPid()) continue
            val cmdline = runCatching { File(entry, "cmdline").readText() }
                .getOrDefault("")
            if (cmdline.isEmpty()) continue
            if (cmdline.contains(HOST_ENTRY) && cmdline.contains(root.absolutePath)) {
                pids.add(pid)
            }
        }
        return pids
    }

    /**
     * Remove a host.lock whose pid is alive but provably not a DSH host.
     *
     * A recycled pid or a leftover test process would otherwise make the gateway
     * reject every start with exit code 75. A real host pid is never removed here.
     */
    private fun clearNonHostHostLock() {
        val file = File(homeDir, ".dsh/mobile-gateway/host.lock")
        val pid = readHostLockPid() ?: return
        if (pid == android.os.Process.myPid() || isHostProcess(pid)) return
        Log.w(TAG, "removing stale host.lock held by non-host pid=$pid")
        file.delete()
    }

    private fun waitForOwnHost(started: Process, hostToken: String, timeoutMs: Long): Boolean {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < deadline) {
            val info = localConnect(quiet = true)
            if (info != null && info.version >= 2 && info.ready && info.hostToken == hostToken) {
                return true
            }
            if (!started.isAlive) {
                // The host writes local-connect.error.json just before exiting;
                // give it a moment to flush so the UI can say why.
                val errorDeadline = System.currentTimeMillis() + 1_500
                while (System.currentTimeMillis() < errorDeadline) {
                    readStartupError()?.let {
                        lastStartupError = it
                        return false
                    }
                    Thread.sleep(100)
                }
                val code = runCatching { started.exitValue() }.getOrDefault(-1)
                lastStartupError = "本机 Agent 进程已退出（退出码 $code），请查看日志"
                return false
            }
            Thread.sleep(200)
        }
        return false
    }

    private fun readStartupError(): String? {
        val file = localConnectErrorFile()
        if (!file.exists()) return null
        return runCatching {
            val json = JSONObject(file.readText())
            when (json.optString("code")) {
                "PORT_IN_USE" -> "本机 Agent 启动失败：网关端口被占用（可能有残留宿主），请重试"
                else -> {
                    val detail = json.optString("message").take(160)
                    "本机 Agent 启动失败：${detail.ifEmpty { json.optString("code", "未知错误") }}"
                }
            }
        }.getOrNull()
    }

    private fun readHostLockPid(): Int? = runCatching {
        val file = File(homeDir, ".dsh/mobile-gateway/host.lock")
        JSONObject(file.readText()).optInt("pid", 0).takeIf { it > 0 }
    }.getOrNull()

    private fun isHostProcess(pid: Int): Boolean {
        if (pid <= 0) return false
        val cmdline = runCatching { File("/proc/$pid/cmdline").readText() }.getOrDefault("")
        if (cmdline.isEmpty()) return false
        return cmdline.contains(HOST_ENTRY) && cmdline.contains(root.absolutePath)
    }

    private fun isProcessAlive(pid: Int): Boolean =
        pid > 0 && File("/proc/$pid").exists()

    /** Kernel state letter from `/proc/<pid>/stat` (`T`/`t` = stopped, `Z` = zombie). */
    private fun processState(pid: Int): Char? = runCatching {
        val stat = File("/proc/$pid/stat").readText()
        val close = stat.lastIndexOf(')')
        if (close < 0 || close + 2 >= stat.length) return@runCatching null
        stat[close + 2]
    }.getOrNull()

    private fun isProcessStopped(pid: Int): Boolean {
        val state = processState(pid) ?: return false
        return state == 'T' || state == 't' || state == 'Z' || state == 'X'
    }

    /** A stopped or wedged host keeps the port open but cannot answer. */
    private fun hostResponsive(pid: Int, port: Int): Boolean {
        if (pid <= 0 || !isProcessAlive(pid) || isProcessStopped(pid)) return false
        if (!isPortOpen(port)) return false
        if (tlsProbe(port, 2500)) return true
        Thread.sleep(500)
        return tlsProbe(port, 2500)
    }

    /**
     * Complete a TLS handshake against the local gateway.
     *
     * TCP connect alone is not a health signal: the kernel accepts connections
     * for a stopped process. The gateway's TLS handshake is served by Node's
     * event loop, so a frozen or runaway host cannot complete it. The
     * certificate is irrelevant here (loopback probe, no data trusted); this is
     * a liveness check, not a security boundary.
     */
    private fun tlsProbe(port: Int, timeoutMs: Int): Boolean {
        if (port <= 0) return false
        return try {
            val trust = object : X509TrustManager {
                override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) = Unit
                override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) = Unit
                override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
            }
            val context = SSLContext.getInstance("TLS")
            context.init(null, arrayOf<X509TrustManager>(trust), SecureRandom())
            (context.socketFactory.createSocket() as SSLSocket).use { socket ->
                socket.soTimeout = timeoutMs
                socket.connect(InetSocketAddress("127.0.0.1", port), timeoutMs)
                socket.startHandshake()
            }
            true
        } catch (error: Throwable) {
            Log.w(TAG, "TLS probe 127.0.0.1:$port failed: ${error.message}")
            false
        }
    }

    private fun currentPid(handle: Process?): Int? = handle?.let { process ->
        runCatching {
            val method = process.javaClass.getMethod("pid")
            (method.invoke(process) as Long).toInt()
        }.getOrNull()
    }

    private fun isPortOpen(port: Int): Boolean = runCatching {
        Socket().use { socket -> socket.connect(InetSocketAddress("127.0.0.1", port), 500) }
        true
    }.getOrDefault(false)

    /** SIGTERM first so DSH can flush session logs, then SIGKILL. */
    private fun terminateHosts(pids: Collection<Int>): Boolean {
        val pending = pids.filter { isProcessAlive(it) }
        if (pending.isEmpty()) return true
        for (pid in pending) sendSignal(pid, "-TERM")
        val deadline = System.currentTimeMillis() + 10_000
        while (System.currentTimeMillis() < deadline) {
            if (pending.none { isProcessAlive(it) }) return true
            Thread.sleep(150)
        }
        for (pid in pending) {
            if (!isProcessAlive(pid)) continue
            Log.w(TAG, "DSH host pid=$pid did not exit in 10s; forcing kill")
            sendSignal(pid, "-KILL")
        }
        val killDeadline = System.currentTimeMillis() + 3_000
        while (System.currentTimeMillis() < killDeadline) {
            if (pending.none { isProcessAlive(it) }) return true
            Thread.sleep(100)
        }
        return pending.none { isProcessAlive(it) }
    }

    private fun sendSignal(pid: Int, signal: String) {
        if (pid <= 0 || pid == android.os.Process.myPid()) return
        runCatching {
            ProcessBuilder("/system/bin/kill", signal, pid.toString())
                .redirectErrorStream(true)
                .start()
                .waitFor()
        }
        if (signal == "-KILL") {
            // Fallback for ROMs without a usable kill binary; same UID only.
            runCatching { android.os.Process.killProcess(pid) }
        }
    }

    private fun localConnectErrorFile() =
        File(homeDir, ".dsh/mobile-gateway/local-connect.error.json")

    companion object {
        private const val TAG = "DshRuntime"
        private const val RUNTIME_VERSION = "dsh-0.2.2-rc.1-android-96"
        // Launch the normal DSH CLI instead of the Desktop host wrapper. The
        // wrapper injects desktop-only package-manager facts that point at a
        // nonexistent primary-runtime layout on Android, which breaks
        // pluginManager installs. The CLI falls back to `pnpm` on PATH, where
        // linkAll() already placed the mobile wrapper.
        private const val HOST_ENTRY = "node_modules/@deepseek-ai/dsh/lib/bin.js"
        private const val WEB_PORT = 3080
        private const val GATEWAY_PORT = 9450
        private const val PREFS = "dsh_runtime"
        private const val KEY_MODEL_API_KEY = "model_api_key"
        private const val KEY_CODEGRAPH_ENABLED = "codegraph_enabled"
        private const val CODEGRAPH_VERSION = "1.6.3"
        private const val CODEGRAPH_ASSET = "codegraph.zip"
        private const val CODEGRAPH_ENTRY = "lib/dist/bin/codegraph.js"
    }
}
